/*
 * Copyright (C) 2026 Milo / Pantheon Plus
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace PantheonLauncher {

    public class LauncherWindow : Gtk.ApplicationWindow, PantheonWayland.ExtendedBehavior {
        // Fixed-per-session transparent outer canvas guarantees 0px vertical search-bar jump
        // on Wayland: Gala's make_centered() anchors this constant-height surface at the
        // upper-quarter pivot while .launcher-card (valign=START) grows strictly downward.
        // Canvas height is computed once per open from monitor geometry, measured font/widget
        // metrics, and config.max_results, and never resizes per keystroke.
        private const int CARD_WIDTH = 640;
        private const int SHADOW_X = 16;
        private const int SHADOW_TOP = 14;
        private const int SHADOW_BOTTOM = 26;
        private const int WINDOW_WIDTH = CARD_WIDTH + SHADOW_X * 2; // 672px
        private const int DEFAULT_WINDOW_HEIGHT = 500;
        private const int FALLBACK_MONITOR_WIDTH = 1920;
        private const int FALLBACK_MONITOR_HEIGHT = 1080;
        private const double MAX_MONITOR_HEIGHT_FRACTION = 0.78;
        private const int CARD_BORDER_Y = 2; // 1px top + 1px bottom on .launcher-card
        private const int TOP_SEP_H = 2;     // 1px border-top + 1px border-bottom on .launcher-top-sep
        private const int ROW_SEP_H = 1;     // 1px min-height on .launcher-row-sep
        private const int CANVAS_SAFETY_PAD = 4;

        // Dynamic per-session layout metrics (recomputed before showing, never per keystroke)
        private int session_canvas_height = DEFAULT_WINDOW_HEIGHT;
        private int session_avail_list_height = 398;
        private int visible_rows_limit = 8;
        private int max_list_height_scroll = 391;
        private int max_list_height_fit = 398;
        private int cached_row_height = 48;
        private bool row_metrics_dirty = true;
        private GLib.Settings? interface_settings = null;

        private const uint FOCUS_ARM_MS = 180;
        private const uint FOCUS_DISMISS_VERIFY_MS = 80;
        private const int64 TOGGLE_DEBOUNCE_US = 200000; // 200ms
        private const uint DEFERRED_CLEAR_MS = 220;
        private const uint DEFERRED_CLOSE_SESSION_MS = 150;
        private const string POPSHELL_BUS_NAME = "com.System76.PopShell";
        private const string POPSHELL_OBJECT_PATH = "/com/System76/PopShell";
        private const string POPSHELL_IFACE_NAME = "com.System76.PopShell";

        private Config config;
        private LauncherService service;
        private PopShellFallbackBridge? fallback_bridge = null;
        private DockOrderTracker dock_order;
        private bool keep_open;
        private bool is_dark = false;

        // UI widgets
        private Gtk.Box canvas;
        private Gtk.Box card;
        private Gtk.Box card_clip;
        private Gtk.Box search_area;
        private Gtk.SearchEntry search_entry;
        private Gtk.Separator top_sep;
        private Gtk.ScrolledWindow scrolled;
        private Gtk.Box list_box;
        private Gtk.Popover? context_popover = null;

        // Result state
        private GenericArray<SearchItem> current_items = new GenericArray<SearchItem> ();
        private GenericArray<ResultRow> current_rows = new GenericArray<ResultRow> ();
        private GenericArray<Gtk.Separator> row_seps = new GenericArray<Gtk.Separator> ();
        private int selected_index = -1;
        private uint64 results_generation = 0;
        private int pending_open_context_id = -1;
        private uint context_probe_source_id = 0;
        private int64 last_context_probe_us = 0;
        private bool suppress_entry_changed = false;
        private bool results_dirty = false;

        // Pointer movement guard (stationary cursor never steals row 0)
        private bool has_open_pointer_pos = false;
        private double open_pointer_x = 0.0;
        private double open_pointer_y = 0.0;
        private bool pointer_moved_since_open = false;

        // Focus-loss auto-dismiss & deferred teardown state machine
        private bool auto_dismiss_armed = false;
        private bool activated_recently = false;
        private uint arm_source_id = 0;
        private uint dismiss_source_id = 0;
        private uint deferred_clear_source_id = 0;
        private uint deferred_close_source_id = 0;
        private int64 opened_monotonic_us = 0;
        private bool hiding = false;
        private Gdk.Surface? connected_surface = null;

        // Alt+Tab-style live window highlight state (com.System76.PopShell)
        private DBusConnection? session_bus = null;
        private bool highlight_active = false;
        private uint32 last_highlight_gen = 0;
        private uint32 last_highlight_id = 0;

        public LauncherWindow (
            Gtk.Application app,
            Config config,
            LauncherService service,
            bool keep_open,
            bool prefer_dark,
            PopShellFallbackBridge? fallback_bridge = null
        ) {
            Object (
                application: app,
                title: I18n.tr ("Launcher", "应用启动器"),
                decorated: false,
                resizable: false,
                modal: false,
                default_width: WINDOW_WIDTH,
                default_height: DEFAULT_WINDOW_HEIGHT,
                hide_on_close: !keep_open
            );

            this.config = config;
            this.service = service;
            this.fallback_bridge = fallback_bridge;
            this.keep_open = keep_open;
            this.dock_order = new DockOrderTracker ();
            this.dock_order.changed.connect (() => {
                if (visible && !hiding && search_entry.text.strip ().length == 0) {
                    service.search ("");
                }
            });

            set_size_request (WINDOW_WIDTH, DEFAULT_WINDOW_HEIGHT);
            add_css_class ("launcher-window");
            set_dark_theme (prefer_dark);

            build_ui ();
            setup_font_metric_watchers ();
            compute_session_layout ();
            setup_controllers ();
            connect_service ();

            this.map.connect_after (on_window_map);
            this.unmap.connect (() => {
                send_clear_highlight ();
            });
            ((Gtk.Widget) this).unrealize.connect (() => {
                connected_surface = null;
            });
            ((Gtk.Widget) this).destroy.connect (() => {
                dock_order.cleanup ();
            });

            if (!keep_open) {
                this.notify["is-active"].connect (on_active_changed);
            }
        }

        public void set_dark_theme (bool dark) {
            is_dark = dark;
            if (dark) {
                add_css_class ("launcher-dark");
            } else {
                remove_css_class ("launcher-dark");
            }
        }

        public bool within_toggle_debounce () {
            if (!visible) {
                return false;
            }
            int64 elapsed = get_monotonic_time () - opened_monotonic_us;
            return elapsed >= 0 && elapsed < TOGGLE_DEBOUNCE_US;
        }

        public void open_launcher (string? initial_query = null) {
            hiding = false;
            activated_recently = false;
            dismiss_context_popover ();
            cancel_focus_timers ();
            cancel_deferred_clear ();
            cancel_deferred_close ();
            auto_dismiss_armed = false;
            reset_pointer_guard ();

            if (results_dirty || current_items.length > 0) {
                clear_results ();
                results_dirty = false;
            }

            if (!visible) {
                compute_session_layout ();
            }

            opened_monotonic_us = get_monotonic_time ();

            string query = initial_query ?? "";
            suppress_entry_changed = true;
            search_entry.text = query;
            search_entry.set_position (-1);
            suppress_entry_changed = false;

            present ();

            service.start ();
            service.search (query);

            Idle.add (() => {
                if (visible) {
                    search_entry.grab_focus ();
                    search_entry.set_position (-1);
                }
                return Source.REMOVE;
            });
        }

        public void hide_launcher (bool send_close_to_service = true) {
            if (hiding) {
                return;
            }
            if (keep_open) {
                return;
            }
            hiding = true;
            cancel_focus_timers ();
            cancel_context_probe ();
            pending_open_context_id = -1;
            auto_dismiss_armed = false;
            send_clear_highlight ();

            // Unmap FIRST before any widget mutation so Gala never snapshots a collapsing
            // empty box and GTK 4.24 does not emit GDK_FRAME_PREPARING warnings.
            set_visible (false);
            dismiss_context_popover ();

            if (send_close_to_service) {
                cancel_deferred_close ();
                service.close_session ();
            }

            results_dirty = true;
            cancel_deferred_clear ();
            deferred_clear_source_id = Timeout.add (DEFERRED_CLEAR_MS, () => {
                deferred_clear_source_id = 0;
                if (!visible) {
                    clear_results ();
                    reset_search_entry ();
                    results_dirty = false;
                }
                return Source.REMOVE;
            });

            hiding = false;
        }

        private void reset_search_entry () {
            suppress_entry_changed = true;
            search_entry.text = "";
            suppress_entry_changed = false;
        }

        private void cancel_deferred_clear () {
            if (deferred_clear_source_id != 0) {
                Source.remove (deferred_clear_source_id);
                deferred_clear_source_id = 0;
            }
        }

        private void cancel_deferred_close () {
            if (deferred_close_source_id != 0) {
                Source.remove (deferred_close_source_id);
                deferred_close_source_id = 0;
            }
        }

        private void cancel_context_probe () {
            if (context_probe_source_id != 0) {
                Source.remove (context_probe_source_id);
                context_probe_source_id = 0;
            }
        }

        private static bool is_wayland_display (Gdk.Display? display) {
            if (display == null) {
                return false;
            }
            return display.get_type ().name () == "GdkWaylandDisplay";
        }

        private void on_window_map () {
            if (!is_wayland_display (get_display ())) {
                return;
            }
            // Bind io_elementary_pantheon_extended_behavior_v1 strictly once per Gdk.Surface!
            // GTK4 keeps the same wl_surface across hide()/present(); calling connect_to_shell()
            // a second time on the same wl_surface triggers Wayland EPROTO (Error 71) in Gala.
            var surface = get_surface ();
            if (surface != null && surface != connected_surface) {
                connect_to_shell ();
                connected_surface = surface;
            }
            set_keep_above ();
            make_centered ();
            if (config.backdrop_dim) {
                make_modal (true);
            }
            focus ();
        }

        private Gdk.Rectangle get_active_monitor_geometry () {
            var fallback = Gdk.Rectangle () {
                x = 0,
                y = 0,
                width = FALLBACK_MONITOR_WIDTH,
                height = FALLBACK_MONITOR_HEIGHT
            };

            var display = get_display ();
            if (display == null) {
                display = Gdk.Display.get_default ();
            }
            if (display == null) {
                return fallback;
            }

            Gdk.Monitor? mon = null;
            var surface = get_surface ();
            if (surface != null) {
                mon = display.get_monitor_at_surface (surface);
            }

            if (mon == null) {
                var monitors = display.get_monitors ();
                uint n = monitors.get_n_items ();
                for (uint i = 0; i < n; i++) {
                    var cand = monitors.get_item (i) as Gdk.Monitor;
                    if (cand != null) {
                        var g = cand.get_geometry ();
                        if (g.x == 0 && g.y == 0) {
                            mon = cand;
                            break;
                        }
                    }
                }
                if (mon == null && n > 0) {
                    mon = monitors.get_item (0) as Gdk.Monitor;
                }
            }

            if (mon == null) {
                return fallback;
            }

            var geom = mon.get_geometry ();
            if (geom.width <= 0 || geom.height <= 0) {
                return fallback;
            }
            return geom;
        }

        private static int measure_widget_height (Gtk.Widget widget, int for_width, int fallback_h) {
            int min_h = 0;
            int nat_h = 0;
            widget.measure (Gtk.Orientation.VERTICAL, for_width, out min_h, out nat_h, null, null);
            int measured = int.max (min_h, nat_h);
            return (measured > 0) ? measured : fallback_h;
        }

        private void setup_font_metric_watchers () {
            var gtk_settings = Gtk.Settings.get_default ();
            if (gtk_settings != null) {
                gtk_settings.notify["gtk-xft-dpi"].connect (() => {
                    row_metrics_dirty = true;
                });
                gtk_settings.notify["gtk-font-name"].connect (() => {
                    row_metrics_dirty = true;
                });
            }
            var src = SettingsSchemaSource.get_default ();
            if (src != null) {
                var schema = src.lookup ("org.gnome.desktop.interface", true);
                if (schema != null && schema.has_key ("text-scaling-factor")) {
                    interface_settings = new GLib.Settings ("org.gnome.desktop.interface");
                    interface_settings.changed["text-scaling-factor"].connect (() => {
                        row_metrics_dirty = true;
                    });
                }
            }
        }

        private int measure_probe_row_height () {
            var probe_item = new SearchItem ();
            probe_item.id = 0;
            probe_item.name = "Application 启动器";
            probe_item.description = "Description 示例说明";
            probe_item.category_icon = new IconSource.from_name ("system-search-symbolic");

            var probe_row = new ResultRow (probe_item, 0);
            list_box.append (probe_row);
            int row_h = measure_widget_height (probe_row, CARD_WIDTH - 2, 48);
            list_box.remove (probe_row);
            return int.max (row_h, 34);
        }

        private void compute_session_layout () {
            var mon_geom = get_active_monitor_geometry ();
            int max_canvas_h = int.max (260, (int) (mon_geom.height * MAX_MONITOR_HEIGHT_FRACTION));

            int search_h = measure_widget_height (search_area, CARD_WIDTH - 2, 60);
            if (row_metrics_dirty) {
                cached_row_height = measure_probe_row_height ();
                row_metrics_dirty = false;
            }
            int row_h = cached_row_height;
            int chrome_h = SHADOW_TOP + SHADOW_BOTTOM + CARD_BORDER_Y + TOP_SEP_H + search_h + CANVAS_SAFETY_PAD;

            int max_avail_list_h = int.max (row_h, max_canvas_h - chrome_h);
            int max_fitting_rows = int.max (1, (max_avail_list_h + ROW_SEP_H) / (row_h + ROW_SEP_H));
            int target_rows = config.max_results.clamp (1, 20);
            int eff_visible_rows = int.min (target_rows, max_fitting_rows);

            int exact_list_h = eff_visible_rows * row_h + int.max (0, eff_visible_rows - 1) * ROW_SEP_H;
            int desired_canvas_h = int.min (max_canvas_h, chrome_h + exact_list_h);
            int avail_list_h = int.max (row_h, desired_canvas_h - chrome_h);

            visible_rows_limit = eff_visible_rows;
            session_avail_list_height = avail_list_h;
            max_list_height_scroll = int.min (avail_list_h, exact_list_h);
            max_list_height_fit = avail_list_h;

            if (desired_canvas_h != session_canvas_height) {
                session_canvas_height = desired_canvas_h;
                set_size_request (WINDOW_WIDTH, session_canvas_height);
                canvas.set_size_request (WINDOW_WIDTH, session_canvas_height);
                set_default_size (WINDOW_WIDTH, session_canvas_height);
            }

            if (scrolled.max_content_height != max_list_height_fit) {
                scrolled.max_content_height = max_list_height_fit;
            }
        }

        private void build_ui () {
            // 1. Fixed-per-session transparent canvas filling the outer shell window
            canvas = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            canvas.add_css_class ("launcher-canvas");
            canvas.halign = Gtk.Align.FILL;
            canvas.valign = Gtk.Align.FILL;
            canvas.hexpand = true;
            canvas.vexpand = true;
            canvas.set_size_request (WINDOW_WIDTH, session_canvas_height);
            set_child (canvas);

            // 2. Top-anchored elementary card (grows strictly downward from fixed top Y)
            card = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            card.add_css_class ("launcher-card");
            card.halign = Gtk.Align.CENTER;
            card.valign = Gtk.Align.START;
            card.vexpand = false;
            card.width_request = CARD_WIDTH;
            card.margin_top = SHADOW_TOP;
            card.margin_start = SHADOW_X;
            card.margin_end = SHADOW_X;
            card.margin_bottom = SHADOW_BOTTOM;
            canvas.append (card);

            // Inner clip container clips full-bleed rows cleanly to the 10px card radius
            // without ever clipping card's outer drop shadow.
            card_clip = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            card_clip.add_css_class ("launcher-card-clip");
            card_clip.overflow = Gtk.Overflow.HIDDEN;
            card_clip.hexpand = true;
            card.append (card_clip);

            // 3. Native elementary Gtk.SearchEntry
            search_area = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            search_area.add_css_class ("launcher-search-area");
            search_area.hexpand = true;
            card_clip.append (search_area);

            search_entry = new Gtk.SearchEntry ();
            search_entry.add_css_class ("launcher-search-entry");
            search_entry.hexpand = true;
            search_entry.valign = Gtk.Align.CENTER;
            search_entry.placeholder_text = I18n.tr (
                "Search apps, windows, or type ? for commands",
                "搜索应用、窗口，或输入 ? 查看全部指令"
            );
            search_entry.set_search_delay (0);
            ((Gtk.Editable) search_entry).changed.connect (on_entry_changed);
            search_entry.activate.connect (on_entry_activate);
            search_entry.stop_search.connect (on_stop_search);
            search_area.append (search_entry);

            // 4. Native elementary embossed hairline + downward-expanding full-bleed results list
            top_sep = new Gtk.Separator (Gtk.Orientation.HORIZONTAL);
            top_sep.add_css_class ("launcher-top-sep");
            top_sep.visible = false;
            card_clip.append (top_sep);

            scrolled = new Gtk.ScrolledWindow ();
            scrolled.add_css_class ("launcher-scroll");
            scrolled.hscrollbar_policy = Gtk.PolicyType.NEVER;
            scrolled.vscrollbar_policy = Gtk.PolicyType.AUTOMATIC;
            scrolled.propagate_natural_height = true;
            scrolled.max_content_height = max_list_height_fit;
            scrolled.visible = false;

            list_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            list_box.add_css_class ("launcher-list");
            scrolled.set_child (list_box);

            card_clip.append (scrolled);
        }

        private void setup_controllers () {
            // Clicking anywhere in the transparent space outside .launcher-card dismisses immediately
            var outside_click = new Gtk.GestureClick ();
            outside_click.button = 0;
            outside_click.propagation_phase = Gtk.PropagationPhase.BUBBLE;
            outside_click.pressed.connect ((n_press, x, y) => {
                Graphene.Rect card_bounds;
                if (card.compute_bounds (canvas, out card_bounds)) {
                    var pt = Graphene.Point () { x = (float) x, y = (float) y };
                    if (card_bounds.contains_point (pt)) {
                        return;
                    }
                }
                if (is_context_popover_open ()) {
                    dismiss_context_popover ();
                } else if (!keep_open) {
                    hide_launcher ();
                }
            });
            canvas.add_controller (outside_click);

            // Capture-phase key controller for shortcuts that Gtk.Entry/Window would otherwise swallow
            var capture_key = new Gtk.EventControllerKey ();
            capture_key.propagation_phase = Gtk.PropagationPhase.CAPTURE;
            capture_key.key_pressed.connect (on_key_capture);
            ((Gtk.Widget) this).add_controller (capture_key);

            // Bubble-phase key controller for Up/Down/Escape/Return so Fcitx 5 IME preedit runs first
            var bubble_key = new Gtk.EventControllerKey ();
            bubble_key.propagation_phase = Gtk.PropagationPhase.BUBBLE;
            bubble_key.key_pressed.connect (on_key_bubble);
            ((Gtk.Widget) this).add_controller (bubble_key);

            // Window-level pointer motion tracker (>2px movement unlocks hover selection)
            var motion = new Gtk.EventControllerMotion ();
            motion.motion.connect ((x, y) => {
                if (!has_open_pointer_pos) {
                    open_pointer_x = x;
                    open_pointer_y = y;
                    has_open_pointer_pos = true;
                    return;
                }
                if (!pointer_moved_since_open) {
                    double dx = x - open_pointer_x;
                    double dy = y - open_pointer_y;
                    if (Math.hypot (dx, dy) > 2.0) {
                        pointer_moved_since_open = true;
                    }
                }
            });
            ((Gtk.Widget) this).add_controller (motion);
        }

        private void connect_service () {
            service.results_updated.connect (on_results_updated);
            service.close_requested.connect (() => {
                hide_launcher ();
            });
            service.fill_requested.connect ((text) => {
                activated_recently = false;
                suppress_entry_changed = false;
                search_entry.text = text;
                search_entry.grab_focus ();
                search_entry.set_position (-1);
            });
            service.context_received.connect (on_context_received);
            service.desktop_entry_requested.connect ((req) => {
                DesktopLauncher.launch (req);
                hide_launcher ();
            });
        }

        private void reset_pointer_guard () {
            has_open_pointer_pos = false;
            pointer_moved_since_open = false;
        }

        private bool is_search_entry_focused () {
            if (search_entry.has_focus) {
                return true;
            }
            var focused = get_focus ();
            return focused != null && focused.is_ancestor (search_entry);
        }

        private void on_entry_changed () {
            if (suppress_entry_changed) {
                return;
            }
            string text = search_entry.text;
            pending_open_context_id = -1;
            cancel_context_probe ();
            dismiss_context_popover ();
            service.search (text);
        }

        private void on_entry_activate () {
            if (is_context_popover_open ()) {
                return;
            }
            activate_selected ();
        }

        private void on_stop_search () {
            if (is_context_popover_open ()) {
                dismiss_context_popover ();
            } else if (keep_open) {
                close ();
            } else {
                hide_launcher ();
            }
        }

        private bool on_key_capture (uint keyval, uint keycode, Gdk.ModifierType state) {
            bool ctrl = (state & Gdk.ModifierType.CONTROL_MASK) != 0;
            bool shift = (state & Gdk.ModifierType.SHIFT_MASK) != 0;
            bool alt = (state & Gdk.ModifierType.ALT_MASK) != 0;

            if (is_context_popover_open ()) {
                if (keyval == Gdk.Key.Escape) {
                    dismiss_context_popover ();
                    return true;
                }
                return false;
            }

            // Ctrl + 1..9 (top row & keypad): immediate Activate(rows[0..8].id)
            if (ctrl && !alt) {
                int digit = keyval_to_digit_index (keyval);
                if (digit >= 0) {
                    activate_index (digit);
                    return true;
                }
            }

            // Ctrl + J / Ctrl + N -> next row
            if (ctrl && !alt && (keyval == Gdk.Key.j || keyval == Gdk.Key.J || keyval == Gdk.Key.n || keyval == Gdk.Key.N)) {
                select_relative (1);
                return true;
            }

            // Ctrl + K / Ctrl + P -> previous row
            if (ctrl && !alt && (keyval == Gdk.Key.k || keyval == Gdk.Key.K || keyval == Gdk.Key.p || keyval == Gdk.Key.P)) {
                select_relative (-1);
                return true;
            }

            // Shift + Tab -> previous row
            if (keyval == Gdk.Key.ISO_Left_Tab || (shift && keyval == Gdk.Key.Tab)) {
                select_relative (-1);
                return true;
            }

            // Tab -> Complete(selected.id)
            if (keyval == Gdk.Key.Tab && !ctrl && !alt && !shift) {
                if (selected_index >= 0 && selected_index < (int) current_items.length) {
                    var item = current_items[selected_index];
                    if (!item.is_notice) {
                        service.complete (item.id);
                    }
                }
                return true;
            }

            // Ctrl + Q -> Quit(selected.id)
            if (ctrl && !alt && (keyval == Gdk.Key.q || keyval == Gdk.Key.Q)) {
                if (selected_index >= 0 && selected_index < (int) current_items.length) {
                    var item = current_items[selected_index];
                    if (!item.is_notice) {
                        service.quit_item (item.id);
                    }
                }
                return true;
            }

            // Ctrl + C -> normal copy if entry has selection, else copy selected description/name & hide
            if (ctrl && !alt && !shift && (keyval == Gdk.Key.c || keyval == Gdk.Key.C)) {
                int sel_start, sel_end;
                if (search_entry.get_selection_bounds (out sel_start, out sel_end) && sel_start != sel_end) {
                    return false;
                }
                if (selected_index >= 0 && selected_index < (int) current_items.length) {
                    var item = current_items[selected_index];
                    if (!item.is_notice) {
                        string copy_text = (item.description.strip ().length > 0) ? item.description : item.name;
                        copy_to_clipboard (copy_text);
                        hide_launcher ();
                    }
                    return true;
                }
                return false;
            }

            // Context menu triggers: Ctrl+Return, Menu, Shift+F10
            if ((ctrl && (keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter)) ||
                keyval == Gdk.Key.Menu ||
                (shift && keyval == Gdk.Key.F10)) {
                if (selected_index >= 0 && selected_index < (int) current_items.length) {
                    request_context_for_row (selected_index);
                }
                return true;
            }

            return false;
        }

        private bool on_key_bubble (uint keyval, uint keycode, Gdk.ModifierType state) {
            if (keyval == Gdk.Key.Escape) {
                if (is_context_popover_open ()) {
                    dismiss_context_popover ();
                } else if (keep_open) {
                    close ();
                } else {
                    hide_launcher ();
                }
                return true;
            }

            if (is_context_popover_open ()) {
                return false;
            }

            if (keyval == Gdk.Key.Down || keyval == Gdk.Key.KP_Down) {
                select_relative (1);
                return true;
            }

            if (keyval == Gdk.Key.Up || keyval == Gdk.Key.KP_Up) {
                select_relative (-1);
                return true;
            }

            if (keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter) {
                if (!is_search_entry_focused ()) {
                    activate_selected ();
                    return true;
                }
                return false;
            }

            return false;
        }

        private static int keyval_to_digit_index (uint keyval) {
            if (keyval >= Gdk.Key.@1 && keyval <= Gdk.Key.@9) {
                return (int) (keyval - Gdk.Key.@1);
            }
            if (keyval >= Gdk.Key.KP_1 && keyval <= Gdk.Key.KP_9) {
                return (int) (keyval - Gdk.Key.KP_1);
            }
            return -1;
        }

        private static bool is_help_item (SearchItem item, string trimmed_query) {
            if (trimmed_query.has_prefix ("?")) {
                return true;
            }
            if (item.category_icon != null && item.category_icon.kind == IconKind.NAME) {
                if (item.category_icon.value == "system-help-symbolic") {
                    return true;
                }
            }
            return false;
        }

        private class WindowSortEntry : GLib.Object {
            public SearchItem item;
            public int dock_index;
            public string app_key;
            public uint64 entity_key;
            public uint64 app_first_key;
            public int orig_index;
        }

        private HashTable<uint64?, string> fetch_window_desktop_entries () {
            var map = new HashTable<uint64?, string> (uint64_hash, uint64_equal);
            if (fallback_bridge != null && fallback_bridge.active) {
                return map;
            }
            var conn = get_session_bus ();
            if (conn == null) {
                return map;
            }
            try {
                var reply = conn.call_sync (
                    POPSHELL_BUS_NAME,
                    POPSHELL_OBJECT_PATH,
                    POPSHELL_IFACE_NAME,
                    "WindowList",
                    null,
                    new VariantType ("(a((uu)sss))"),
                    DBusCallFlags.NO_AUTO_START,
                    250,
                    null
                );
                if (reply != null && reply.n_children () >= 1) {
                    var arr = reply.get_child_value (0);
                    size_t n = arr.n_children ();
                    for (size_t i = 0; i < n; i++) {
                        var row = arr.get_child_value (i);
                        if (row.n_children () < 4) {
                            continue;
                        }
                        var ent = row.get_child_value (0);
                        uint32 gen = ent.get_child_value (0).get_uint32 ();
                        uint32 wid = ent.get_child_value (1).get_uint32 ();
                        string desktop_entry = row.get_child_value (3).get_string ();
                        if (desktop_entry.length > 0) {
                            uint64 key = ((uint64) gen << 32) | (uint64) wid;
                            map.insert (key, desktop_entry);
                        }
                    }
                }
            } catch (Error e) {
                // Fall back cleanly to icon/description matching below
            }
            return map;
        }

        private void sort_empty_query_windows (GenericArray<SearchItem> items) {
            int[] slot_indices = {};
            for (int i = 0; i < (int) items.length; i++) {
                var it = items[i];
                if (it.is_window && !it.is_notice) {
                    slot_indices += i;
                }
            }
            if (slot_indices.length < 2) {
                return;
            }

            var entity_to_desktop = fetch_window_desktop_entries ();
            var win_entries = new GenericArray<WindowSortEntry> ();
            var min_key_by_app = new HashTable<string, uint64?> (str_hash, str_equal);

            for (int i = 0; i < slot_indices.length; i++) {
                int slot = slot_indices[i];
                var it = items[slot];
                uint64 ekey = ((uint64) it.window_gen << 32) | (uint64) it.window_id;

                string? desktop_entry = null;
                if (fallback_bridge != null && fallback_bridge.active) {
                    desktop_entry = fallback_bridge.lookup_cached_desktop_entry (ekey);
                } else {
                    desktop_entry = entity_to_desktop.lookup (ekey);
                }

                string? icon_name = (it.icon != null && it.icon.kind == IconKind.NAME)
                    ? it.icon.value
                    : null;

                string desc_app = it.description;
                int sep_idx = desc_app.index_of (" · ");
                if (sep_idx > 0) {
                    desc_app = desc_app.substring (0, sep_idx);
                }

                string?[] candidates = { desktop_entry, icon_name, desc_app };
                int dock_idx;
                string app_key = dock_order.resolve_app_key (
                    candidates,
                    "win:%llu".printf (ekey),
                    out dock_idx
                );

                var entry = new WindowSortEntry ();
                entry.item = it;
                entry.dock_index = dock_idx;
                entry.app_key = app_key;
                entry.entity_key = ekey;
                entry.app_first_key = ekey;
                entry.orig_index = i;
                win_entries.add (entry);

                uint64? cur_min = min_key_by_app.lookup (app_key);
                if (cur_min == null || ekey < (!) cur_min) {
                    min_key_by_app.insert (app_key, ekey);
                }
            }

            for (uint i = 0; i < win_entries.length; i++) {
                var e = win_entries[i];
                uint64? min_key = min_key_by_app.lookup (e.app_key);
                if (min_key != null) {
                    e.app_first_key = (!) min_key;
                }
            }

            // Preserve SearchItem.id verbatim while enforcing fixed left-to-right Dock order
            win_entries.sort ((a, b) => {
                if (a.dock_index != b.dock_index) {
                    return (a.dock_index < b.dock_index) ? -1 : 1;
                }
                if (a.dock_index == int.MAX) {
                    if (a.app_first_key != b.app_first_key) {
                        return (a.app_first_key < b.app_first_key) ? -1 : 1;
                    }
                    int key_cmp = strcmp (a.app_key, b.app_key);
                    if (key_cmp != 0) {
                        return key_cmp;
                    }
                }
                if (a.entity_key != b.entity_key) {
                    return (a.entity_key < b.entity_key) ? -1 : 1;
                }
                if (a.orig_index != b.orig_index) {
                    return (a.orig_index < b.orig_index) ? -1 : 1;
                }
                return 0;
            });

            for (int i = 0; i < slot_indices.length; i++) {
                items[slot_indices[i]] = win_entries[i].item;
            }
        }

        private static uint uint64_hash (uint64? key) {
            if (key == null) {
                return 0;
            }
            uint64 v = (!) key;
            return (uint) (v ^ (v >> 32));
        }

        private static bool uint64_equal (uint64? a, uint64? b) {
            if (a == null || b == null) {
                return a == b;
            }
            uint64 va = (!) a;
            uint64 vb = (!) b;
            return va == vb;
        }

        private void on_results_updated (GenericArray<SearchItem> items) {
            if (!visible || hiding) {
                return;
            }
            dismiss_context_popover ();
            clear_results ();
            results_generation++;
            pending_open_context_id = -1;

            for (uint i = 0; i < items.length; i++) {
                current_items.add (items[i]);
            }

            if (search_entry.text.strip ().length == 0) {
                sort_empty_query_windows (current_items);
            }

            if (current_items.length == 0) {
                top_sep.visible = false;
                scrolled.visible = false;
                send_clear_highlight ();
                return;
            }

            for (int i = 0; i < (int) current_items.length; i++) {
                if (i > 0) {
                    var sep = new Gtk.Separator (Gtk.Orientation.HORIZONTAL);
                    sep.add_css_class ("launcher-row-sep");
                    row_seps.add (sep);
                    list_box.append (sep);
                }

                var row = new ResultRow (current_items[i], i);
                row.activated.connect ((idx) => {
                    activate_index (idx);
                });
                row.context_requested.connect ((idx) => {
                    select_index (idx, false);
                    request_context_for_row (idx);
                });
                row.pointer_entered.connect ((idx) => {
                    if (pointer_moved_since_open && !is_context_popover_open ()) {
                        select_index (idx, false);
                    }
                });

                current_rows.add (row);
                list_box.append (row);
            }

            int target_rows = config.max_results.clamp (1, 20);
            int first_row_h = measure_widget_height (current_rows[0], CARD_WIDTH - 2, 48);
            int max_fitting_rows = int.max (1, (session_avail_list_height + ROW_SEP_H) / (first_row_h + ROW_SEP_H));
            int eff_rows = int.min (target_rows, max_fitting_rows);

            int acc_h = 0;
            int exact_rows = 0;
            int scan_limit = int.min ((int) current_rows.length, target_rows);
            for (int i = 0; i < scan_limit; i++) {
                int rh = measure_widget_height (current_rows[i], CARD_WIDTH - 2, first_row_h);
                int step = (i > 0) ? (ROW_SEP_H + rh) : rh;
                if (exact_rows > 0 && acc_h + step > session_avail_list_height) {
                    break;
                }
                acc_h += step;
                exact_rows++;
            }

            visible_rows_limit = int.max (1, (exact_rows > 0) ? exact_rows : eff_rows);
            max_list_height_scroll = int.min (
                session_avail_list_height,
                int.max (first_row_h, (exact_rows > 0) ? acc_h : (eff_rows * first_row_h + int.max (0, eff_rows - 1) * ROW_SEP_H))
            );
            max_list_height_fit = session_avail_list_height;

            scrolled.max_content_height = ((int) current_items.length <= visible_rows_limit)
                ? max_list_height_fit
                : max_list_height_scroll;

            top_sep.visible = true;
            scrolled.visible = true;

            // Reset scroll to top and select row 0
            var vadj = scrolled.get_vadjustment ();
            if (vadj != null) {
                vadj.set_value (0.0);
            }

            if (!current_items[0].is_notice) {
                select_index (0, false);
            } else {
                selected_index = -1;
                send_clear_highlight ();
            }

            schedule_visible_context_probe ();
        }

        private void schedule_visible_context_probe () {
            cancel_context_probe ();
            uint64 probe_gen = results_generation;
            string trimmed_query = search_entry.text.strip ();
            context_probe_source_id = Idle.add (() => {
                context_probe_source_id = 0;
                if (probe_gen != results_generation || !visible || hiding) {
                    return Source.REMOVE;
                }
                int limit = int.min ((int) current_rows.length, visible_rows_limit);
                uint[] probe_ids = {};
                for (int i = 0; i < limit; i++) {
                    var row = current_rows[i];
                    if (row.context_probed) {
                        continue;
                    }
                    row.context_probed = true;
                    if (row.item.is_notice || is_help_item (row.item, trimmed_query)) {
                        continue;
                    }
                    probe_ids += row.item.id;
                }
                if (probe_ids.length > 0) {
                    last_context_probe_us = get_monotonic_time ();
                    service.request_contexts (probe_ids);
                }
                return Source.REMOVE;
            });
        }

        private void clear_results () {
            results_generation++;
            pending_open_context_id = -1;
            cancel_context_probe ();
            last_context_probe_us = 0;

            current_items.remove_range (0, current_items.length);
            current_rows.remove_range (0, current_rows.length);
            row_seps.remove_range (0, row_seps.length);
            selected_index = -1;

            Gtk.Widget? child = list_box.get_first_child ();
            while (child != null) {
                Gtk.Widget? next = child.get_next_sibling ();
                list_box.remove (child);
                child = next;
            }

            top_sep.visible = false;
            scrolled.visible = false;
        }

        private void select_relative (int delta) {
            int count = (int) current_rows.length;
            if (count == 0) {
                return;
            }
            if (count == 1 && current_items[0].is_notice) {
                return;
            }

            // Re-arm pointer guard on keyboard nav so stationary mouse never steals back focus
            reset_pointer_guard ();

            int next;
            if (selected_index < 0) {
                next = (delta > 0) ? 0 : (count - 1);
            } else {
                next = (selected_index + delta) % count;
                if (next < 0) {
                    next += count;
                }
            }

            select_index (next, true);
        }

        private void select_index (int index, bool scroll_into_view) {
            int count = (int) current_rows.length;
            if (index < 0 || index >= count) {
                return;
            }
            if (current_items[index].is_notice) {
                return;
            }

            if (selected_index >= 0 && selected_index < count) {
                current_rows[selected_index].set_selected (false);
            }
            if (selected_index != index) {
                pending_open_context_id = -1;
            }
            selected_index = index;
            current_rows[selected_index].set_selected (true);

            // Silently probe scrolled rows beyond the initial visible window when selected
            if (selected_index >= visible_rows_limit && !current_rows[selected_index].context_probed) {
                var row = current_rows[selected_index];
                row.context_probed = true;
                if (!row.item.is_notice && !is_help_item (row.item, search_entry.text.strip ())) {
                    last_context_probe_us = get_monotonic_time ();
                    service.request_context (row.item.id);
                }
            }

            update_separator_visibility ();
            sync_window_highlight ();

            if (scroll_into_view) {
                scroll_row_into_view (current_rows[selected_index]);
            }
        }

        private DBusConnection? get_session_bus () {
            if (session_bus != null && !session_bus.closed) {
                return session_bus;
            }
            if (application != null) {
                var app_conn = application.get_dbus_connection ();
                if (app_conn != null && !app_conn.closed) {
                    session_bus = app_conn;
                    return session_bus;
                }
            }
            try {
                session_bus = Bus.get_sync (BusType.SESSION, null);
                return session_bus;
            } catch (Error e) {
                return null;
            }
        }

        private void sync_window_highlight () {
            if (!visible || hiding) {
                send_clear_highlight ();
                return;
            }
            if (selected_index >= 0 && selected_index < (int) current_items.length) {
                var item = current_items[selected_index];
                if (item.is_window && !item.is_notice) {
                    send_window_highlight (item.window_gen, item.window_id);
                    return;
                }
            }
            send_clear_highlight ();
        }

        private void send_window_highlight (uint32 gen, uint32 id) {
            if (highlight_active && last_highlight_gen == gen && last_highlight_id == id) {
                return;
            }
            var conn = get_session_bus ();
            if (conn == null) {
                return;
            }
            highlight_active = true;
            last_highlight_gen = gen;
            last_highlight_id = id;
            conn.call.begin (
                POPSHELL_BUS_NAME,
                POPSHELL_OBJECT_PATH,
                POPSHELL_IFACE_NAME,
                "WindowHighlight",
                new Variant ("((uu))", gen, id),
                null,
                DBusCallFlags.NO_AUTO_START,
                500,
                null,
                (obj, res) => {
                    try {
                        conn.call.end (res);
                    } catch (Error e) {
                        // Silently ignore when Gala plugin is absent or older
                    }
                }
            );
        }

        private void send_clear_highlight () {
            if (!highlight_active) {
                return;
            }
            highlight_active = false;
            last_highlight_gen = 0;
            last_highlight_id = 0;
            var conn = get_session_bus ();
            if (conn == null) {
                return;
            }
            conn.call.begin (
                POPSHELL_BUS_NAME,
                POPSHELL_OBJECT_PATH,
                POPSHELL_IFACE_NAME,
                "ClearHighlight",
                null,
                null,
                DBusCallFlags.NO_AUTO_START,
                500,
                null,
                (obj, res) => {
                    try {
                        conn.call.end (res);
                    } catch (Error e) {
                        // Silently ignore when Gala plugin is absent or older
                    }
                }
            );
        }

        private void update_separator_visibility () {
            for (int i = 0; i < (int) row_seps.length; i++) {
                // Separator i sits between row i and row i+1
                bool adjacent_to_selected = (selected_index == i || selected_index == i + 1);
                if (adjacent_to_selected) {
                    row_seps[i].add_css_class ("hidden-sep");
                } else {
                    row_seps[i].remove_css_class ("hidden-sep");
                }
            }
        }

        private void scroll_row_into_view (ResultRow row) {
            var vadj = scrolled.get_vadjustment ();
            if (vadj == null) {
                return;
            }
            Graphene.Rect rect;
            if (!row.compute_bounds (list_box, out rect)) {
                return;
            }
            double top = rect.origin.y;
            double bottom = top + rect.size.height;
            double page_top = vadj.value;
            double page_size = vadj.page_size;
            double page_bottom = page_top + page_size;

            if (top < page_top) {
                vadj.set_value (Math.fmax (0.0, top));
            } else if (bottom > page_bottom) {
                double max_val = Math.fmax (0.0, vadj.upper - page_size);
                vadj.set_value (Math.fmin (max_val, bottom - page_size));
            }
        }

        private void activate_selected () {
            if (selected_index >= 0 && selected_index < (int) current_items.length) {
                activate_index (selected_index);
            }
        }

        private void activate_index (int index) {
            if (hiding || !visible) {
                return;
            }
            if (index < 0 || index >= (int) current_items.length) {
                return;
            }
            var item = current_items[index];
            if (item.is_notice) {
                return;
            }

            activated_recently = true;
            service.activate (item.id);

            // pop_shell NEVER emits "Close" on Activate for open windows.
            // Unmap immediately without sending "Close" yet so our keep_above
            // surface never fights Gala's FocusWindow, then close the session
            // cleanly 150ms later if the launcher is still hidden.
            if (item.is_window) {
                hide_launcher (false);
                cancel_deferred_close ();
                deferred_close_source_id = Timeout.add (DEFERRED_CLOSE_SESSION_MS, () => {
                    deferred_close_source_id = 0;
                    if (!visible) {
                        service.close_session ();
                    }
                    return Source.REMOVE;
                });
            }
        }

        private void request_context_for_row (int index) {
            if (index < 0 || index >= (int) current_rows.length) {
                return;
            }
            var row = current_rows[index];
            if (row.item.is_notice) {
                return;
            }

            // Open immediately from cached context options (0ms latency)
            if (row.context_options != null && row.context_options.length > 0) {
                pending_open_context_id = -1;
                open_context_popover (row);
                return;
            }

            // Scrolled row (> visible_rows_limit) or triggered before idle probe ran: probe on demand
            if (!row.context_probed) {
                row.context_probed = true;
                if (is_help_item (row.item, search_entry.text.strip ())) {
                    return;
                }
                pending_open_context_id = (int) row.item.id;
                last_context_probe_us = get_monotonic_time ();
                service.request_context (row.item.id);
                return;
            }

            // Already probed and currently empty: only arm pending open if a probe reply
            // could still be in flight (<100ms); otherwise do nothing (no dead empty popover).
            int64 since_probe = get_monotonic_time () - last_context_probe_us;
            if (last_context_probe_us > 0 && since_probe >= 0 && since_probe < 100000) {
                pending_open_context_id = (int) row.item.id;
            }
        }

        private void on_context_received (uint item_id, GenericArray<ContextOption> options) {
            if (!visible || hiding) {
                return;
            }

            ResultRow? target_row = null;
            for (int i = 0; i < (int) current_rows.length; i++) {
                if (current_rows[i].item.id == item_id) {
                    target_row = current_rows[i];
                    break;
                }
            }

            if (target_row == null || target_row.item.is_notice) {
                return;
            }

            target_row.set_context_options (options);

            if (pending_open_context_id == (int) item_id) {
                pending_open_context_id = -1;
                if (target_row.context_options != null && target_row.context_options.length > 0) {
                    open_context_popover (target_row);
                }
            }
        }

        private void open_context_popover (ResultRow target_row) {
            var options = target_row.context_options;
            if (options == null || options.length == 0) {
                return;
            }
            uint item_id = target_row.item.id;

            dismiss_context_popover ();

            var pop = new Gtk.Popover ();
            pop.add_css_class ("launcher-context-popover");
            pop.autohide = true;
            pop.has_arrow = true;
            pop.position = Gtk.PositionType.BOTTOM;

            var menu_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            menu_box.add_css_class ("launcher-context-box");

            Gtk.Button? first_btn = null;
            for (uint i = 0; i < options.length; i++) {
                var opt = options[i];
                uint opt_id = opt.id;
                var btn = new Gtk.Button.with_label (opt.name);
                btn.add_css_class ("flat");
                btn.add_css_class ("launcher-context-item");
                var lbl = btn.get_child () as Gtk.Label;
                if (lbl != null) {
                    lbl.xalign = 0.0f;
                }
                btn.clicked.connect (() => {
                    activated_recently = true;
                    dismiss_context_popover ();
                    service.activate_context (item_id, opt_id);
                });
                if (first_btn == null) {
                    first_btn = btn;
                }
                menu_box.append (btn);
            }

            pop.set_child (menu_box);

            Gtk.Widget anchor = (target_row.context_btn != null && target_row.context_btn.visible)
                ? (Gtk.Widget) target_row.context_btn
                : (Gtk.Widget) target_row;
            pop.set_parent (anchor);
            pop.closed.connect (() => {
                if (context_popover == pop) {
                    context_popover = null;
                }
                pop.unparent ();
                if (visible && !hiding) {
                    search_entry.grab_focus ();
                    if (!keep_open && !is_active && auto_dismiss_armed && dismiss_source_id == 0) {
                        dismiss_source_id = Timeout.add (FOCUS_DISMISS_VERIFY_MS, check_focus_dismiss);
                    }
                }
            });

            context_popover = pop;
            if (dismiss_source_id != 0) {
                Source.remove (dismiss_source_id);
                dismiss_source_id = 0;
            }

            pop.popup ();
            if (first_btn != null) {
                first_btn.grab_focus ();
            }
        }

        private bool is_context_popover_open () {
            return context_popover != null && context_popover.visible;
        }

        private void dismiss_context_popover () {
            if (context_popover != null) {
                var pop = context_popover;
                context_popover = null;
                pop.popdown ();
                if (pop.get_parent () != null) {
                    pop.unparent ();
                }
            }
        }

        private void copy_to_clipboard (string text) {
            var display = get_display ();
            if (display != null) {
                display.get_clipboard ().set_text (text);
            }

            // Persist clipboard via wl-copy on Wayland so content survives immediate window hide
            if (is_wayland_display (display)) {
                string? wl_copy = Environment.find_program_in_path ("wl-copy");
                if (wl_copy != null) {
                    try {
                        var sub = new Subprocess (
                            SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE,
                            wl_copy
                        );
                        var pipe = sub.get_stdin_pipe ();
                        if (pipe != null) {
                            size_t written;
                            pipe.write_all (text.data, out written, null);
                            pipe.close (null);
                        }
                    } catch (Error e) {
                        // Gdk.Clipboard already set above
                    }
                }
            }
        }

        // Focus-loss auto-dismiss state machine
        private void cancel_focus_timers () {
            if (arm_source_id != 0) {
                Source.remove (arm_source_id);
                arm_source_id = 0;
            }
            if (dismiss_source_id != 0) {
                Source.remove (dismiss_source_id);
                dismiss_source_id = 0;
            }
        }

        private void on_active_changed () {
            if (keep_open || hiding || !visible) {
                return;
            }

            if (is_active) {
                if (dismiss_source_id != 0) {
                    Source.remove (dismiss_source_id);
                    dismiss_source_id = 0;
                }
                if (!auto_dismiss_armed && arm_source_id == 0) {
                    arm_source_id = Timeout.add (FOCUS_ARM_MS, () => {
                        arm_source_id = 0;
                        if (visible && !hiding && is_active) {
                            auto_dismiss_armed = true;
                        }
                        return Source.REMOVE;
                    });
                }
                return;
            }

            // Never dismiss while a Gtk.Popover context menu is open
            if (is_context_popover_open ()) {
                return;
            }

            // If focus dropped right after an item activation (even < 180ms after open),
            // hide immediately without waiting for arming or verification timers.
            if (activated_recently) {
                hide_launcher ();
                return;
            }

            // Before stably active for FOCUS_ARM_MS (e.g., Super-key release bounce), cancel arming and wait
            if (!auto_dismiss_armed) {
                if (arm_source_id != 0) {
                    Source.remove (arm_source_id);
                    arm_source_id = 0;
                }
                return;
            }

            // Require focus to remain lost for FOCUS_DISMISS_VERIFY_MS before hiding
            if (dismiss_source_id == 0) {
                dismiss_source_id = Timeout.add (FOCUS_DISMISS_VERIFY_MS, check_focus_dismiss);
            }
        }

        private bool check_focus_dismiss () {
            dismiss_source_id = 0;
            if (visible && !hiding && !keep_open && !is_active && !is_context_popover_open ()) {
                hide_launcher ();
            }
            return Source.REMOVE;
        }
    }
}
