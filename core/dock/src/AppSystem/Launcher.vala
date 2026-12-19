/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2022-2025 elementary, Inc. (https://elementary.io)
 */

public class Dock.Launcher : BaseItem {
    private const string ACTION_GROUP_PREFIX = "launcher";
    private const string ACTION_PREFIX = ACTION_GROUP_PREFIX + ".";
    private const string PINNED_ACTION = "pinned";

    private const int DND_TIMEOUT = 1000;

    private static Settings keybinding_settings;
    private static Settings? notify_settings;

    static construct {
        if (SettingsSchemaSource.get_default ().lookup ("io.elementary.notifications", true) != null) {
            notify_settings = new Settings ("io.elementary.notifications");
        }

        keybinding_settings = new GLib.Settings ("io.elementary.dock.keybindings");
    }

    // Matches icon size and padding in Launcher.css
    public const int ICON_SIZE = 48;
    public const int PADDING = 6;

    public App app { get; construct; }

    private Gtk.Box running_box;
    private Gtk.Image image;
    private Gtk.Label badge;
    private Gtk.Revealer progress_revealer;
    private Gtk.Revealer running_revealer;
    private Adw.TimedAnimation badge_fade;
    private Adw.TimedAnimation badge_scale;
    private Adw.TimedAnimation bounce_up;
    private Adw.TimedAnimation bounce_down;
    private Adw.TimedAnimation shake;

    private Gtk.Image? second_running_indicator;
    private Menu running_section;
    private ulong icon_theme_changed_id = 0;
    private bool multiple_windows_open {
        set {
            if (value && second_running_indicator == null) {
                second_running_indicator = new Gtk.Image.from_icon_name ("pager-checked-symbolic");
                second_running_indicator.add_css_class ("running-indicator");
                running_box.append (second_running_indicator);
            } else if (!value && second_running_indicator != null) {
                running_box.remove (second_running_indicator);
                second_running_indicator = null;
            }
        }
    }

    private Binding current_count_binding;

    private int drag_offset_x = 0;
    private int drag_offset_y = 0;

    private uint queue_dnd_cycle_id = 0;

    private const Gdk.ModifierType CLICK_MODIFIER_MASK =
        Gdk.ModifierType.SHIFT_MASK | Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK;

    private bool flagged_for_removal = false;
    private bool shift_on_press = false;
    private bool modifier_on_press = false;
    private uint64 focused_uid_on_press = 0;
    private bool dragging_pull = false;
    private bool pulled_to_window = false;
    private bool awaiting_pull_release = false;
    private uint pull_release_timeout_id = 0;
    private int64 last_pull_drag_end_us = 0;
    private ulong drag_pulled_handler_id = 0;
    private ulong drag_released_handler_id = 0;
    private ulong dismiss_popovers_handler_id = 0;

    public Launcher (App app) {
        Object (app: app, group: Group.LAUNCHER);
    }

    class construct {
        set_css_name ("launcher");
    }

    construct {
        var action_group = new SimpleActionGroup ();
        action_group.add_action (new PropertyAction (PINNED_ACTION, app, "pinned"));
        insert_action_group (ACTION_GROUP_PREFIX, action_group);

        insert_action_group (App.ACTION_GROUP_PREFIX, app.app_action_group);

        var shell_section = new Menu ();
        shell_section.append (_("Keep in Dock"), ACTION_PREFIX + PINNED_ACTION);

        if (Environment.find_program_in_path ("io.elementary.appcenter") != null) {
            shell_section.append (_("Uninstall"), App.ACTION_PREFIX + App.UNINSTALL_ACTION);
            shell_section.append (_("View in AppCenter"), App.ACTION_PREFIX + App.VIEW_ACTION);
        }

        running_section = new Menu ();

        var menu = new Menu ();
        menu.append_section (null, app.app_action_menu);
        menu.append_section (null, shell_section);
        menu.append_section (null, running_section);

        update_running_menu ();

        popover_menu = new Gtk.PopoverMenu.from_model (menu) {
            autohide = true,
            position = TOP
        };
        // We need to set offset because dock window's height is 1px larger than its visible area
        // If we don't do that, the struts prevent popover from showing
        popover_menu.set_offset (0, -1);
        popover_menu.set_parent (this);

        update_tooltip ();
        notify["current-pos"].connect (update_tooltip);
        keybinding_settings.changed.connect (update_tooltip);

        image = new Gtk.Image ();
        update_crisp_icon ();

        var display = Gdk.Display.get_default ();
        if (display != null) {
            icon_theme_changed_id = Gtk.IconTheme.get_for_display (display).changed.connect (update_crisp_icon);
        }

        badge = new Gtk.Label ("!");
        badge.add_css_class (Granite.STYLE_CLASS_BADGE);

        var badge_container = new Granite.Bin () {
            can_target = false,
            child = badge,
            halign = END,
            valign = START,
            overflow = VISIBLE
        };

        progress_revealer = new Gtk.Revealer () {
            can_target = false,
            transition_type = CROSSFADE
        };

        overlay.child = image;
        overlay.add_overlay (badge_container);
        overlay.add_overlay (progress_revealer);

        var running_indicator = new Gtk.Image.from_icon_name ("pager-checked-symbolic");
        running_indicator.add_css_class ("running-indicator");

        running_box = new Gtk.Box (HORIZONTAL, 0) {
            halign = CENTER
        };
        running_box.append (running_indicator);

        running_revealer = new Gtk.Revealer () {
            can_target = false,
            child = running_box,
            overflow = VISIBLE,
            transition_type = CROSSFADE,
            valign = END
        };

        insert_child_after (running_revealer, bin);

        // We have to destroy the progressbar when it is not needed otherwise it will
        // cause continuous layouting of the surface see https://github.com/elementary/dock/issues/279
        progress_revealer.notify["child-revealed"].connect (() => {
            if (!progress_revealer.child_revealed) {
                progress_revealer.child = null;
            }
        });

        app.launched.connect (animate_launch);

        var bounce_animation_target = new Adw.CallbackAnimationTarget ((val) => {
            var height = overlay.get_height ();
            var width = overlay.get_width ();

            overlay.allocate (
                width, height, -1,
                new Gsk.Transform ().translate (Graphene.Point () { y = (int) val })
            );
        });

        bounce_down = new Adw.TimedAnimation (
            this,
            0,
            0,
            600,
            bounce_animation_target
        ) {
            easing = EASE_OUT_BOUNCE
        };
        bounce_down.done.connect (() => {
            if (app.launching) {
                Timeout.add_once (200, animate_launch);
            }
        });

        bounce_up = new Adw.TimedAnimation (
            this,
            0,
            0,
            200,
            bounce_animation_target
        ) {
            easing = EASE_IN_OUT_QUAD
        };
        bounce_up.done.connect (bounce_down.play);

        shake = new Adw.TimedAnimation (
            this,
            0,
            0,
            70,
            new Adw.CallbackAnimationTarget ((val) => {
                var height = overlay.get_height ();
                var width = overlay.get_width ();

                overlay.allocate (
                    width, height, -1,
                    new Gsk.Transform ().translate (Graphene.Point () { x = (int) val })
                );
            })
        ) {
            easing = EASE_OUT_CIRC,
            reverse = true
        };

        badge_scale = new Adw.TimedAnimation (
            badge, 0.25, 1,
            Granite.TRANSITION_DURATION_OPEN,
            new Adw.CallbackAnimationTarget ((val) => {
                var height = badge_container.get_height ();
                var width = badge_container.get_width ();

                var x = (float) (width - (val * width)) / 2;
                var y = (float) (height - (val * height)) / 2;

                badge.allocate (
                    width, height, -1,
                    new Gsk.Transform ().scale ((float) val, (float) val).translate (Graphene.Point ().init (x, y))
                );
            })
        );

        badge_fade = new Adw.TimedAnimation (
            badge, 0, 1,
            Granite.TRANSITION_DURATION_OPEN,
            new Adw.CallbackAnimationTarget ((val) => {
                badge.opacity = val;
            })
        ) {
            easing = EASE_IN_OUT_QUAD
        };

        gesture_click.button = 0;
        gesture_click.pressed.connect (() => {
            var press_state = query_current_modifiers (gesture_click);
            shift_on_press = (press_state & Gdk.ModifierType.SHIFT_MASK) != 0;
            modifier_on_press = (press_state & CLICK_MODIFIER_MASK) != 0;
            focused_uid_on_press = find_focused_foreground_uid ();
        });
        gesture_click.cancel.connect (() => {
            shift_on_press = false;
            modifier_on_press = false;
            focused_uid_on_press = 0;
        });
        gesture_click.stopped.connect (() => {
            shift_on_press = false;
            modifier_on_press = false;
            focused_uid_on_press = 0;
        });
        gesture_click.released.connect (on_click_released);

        var long_press = new Gtk.GestureLongPress () {
            touch_only = true
        };
        long_press.pressed.connect (() => {
            popover_menu.popup ();
            popover_tooltip.popdown ();
        });
        add_controller (long_press);

        var scroll_controller = new Gtk.EventControllerScroll (VERTICAL);
        add_controller (scroll_controller);
        scroll_controller.scroll.connect ((dx, dy) => {
            app.next_window.begin (dy > 0);
            return Gdk.EVENT_STOP;
        });

        bind_property ("icon-size", image, "pixel-size", SYNC_CREATE);
        notify["icon-size"].connect (update_crisp_icon);
        notify["scale-factor"].connect (update_crisp_icon);

        app.notify["count-visible"].connect (update_badge_revealed);
        update_badge_revealed ();
        current_count_binding = app.bind_property ("current_count", badge, "label", SYNC_CREATE,
            (binding, srcval, ref targetval) => {
                var src = (int64) srcval;

                if (src > 0) {
                    targetval.set_string ("%lld".printf (src));
                } else {
                    targetval.set_string ("!");
                }

                return true;
            }, null
        );

        if (notify_settings != null) {
            notify_settings.changed["do-not-disturb"].connect (update_badge_revealed);
        }

        app.notify["progress-visible"].connect (update_progress_revealer);
        update_progress_revealer ();

        app.notify["running-on-active-workspace"].connect (update_active_state);
        app.notify["running"].connect (update_active_state);
        app.notify["running-in-tray"].connect (update_active_state);
        app.notify["running"].connect (update_running_menu);
        app.notify["running-in-tray"].connect (update_running_menu);
        app.windows_updated.connect (update_running_menu);
        update_active_state ();

        notify["moving"].connect (() => {
            running_revealer.reveal_child = !moving && state != HIDDEN;
        });

        notify["state"].connect (() => {
            running_revealer.reveal_child = (state != HIDDEN) && !moving;
            running_revealer.sensitive = state == ACTIVE;
        });

        var drop_controller_motion = new Gtk.DropControllerMotion ();
        add_controller (drop_controller_motion);
        drop_controller_motion.enter.connect (queue_dnd_cycle);
        drop_controller_motion.leave.connect (remove_dnd_cycle);

        drag_pulled_handler_id = WindowSystem.get_default ().dock_icon_drag_pulled.connect (on_dock_icon_drag_pulled);
        drag_released_handler_id = WindowSystem.get_default ().dock_icon_drag_released.connect (on_dock_icon_drag_released);
        dismiss_popovers_handler_id = WindowSystem.get_default ().dock_dismiss_popovers.connect (() => {
            if (popover_menu != null && popover_menu.visible) {
                popover_menu.popdown ();
            }
        });
    }

    ~Launcher () {
        disconnect_launcher_signals ();
        if (popover_menu != null) {
            var pm = popover_menu;
            popover_menu = null;
            pm.unparent ();
            pm.dispose ();
        }
    }

    private void clear_pull_release_wait () {
        awaiting_pull_release = false;
        remove_css_class ("pull-placeholder");
        if (pull_release_timeout_id != 0) {
            Source.remove (pull_release_timeout_id);
            pull_release_timeout_id = 0;
        }
    }

    private void arm_pull_release_failsafe () {
        if (pull_release_timeout_id != 0) {
            Source.remove (pull_release_timeout_id);
        }
        pull_release_timeout_id = Timeout.add_seconds (20, () => {
            pull_release_timeout_id = 0;
            awaiting_pull_release = false;
            remove_css_class ("pull-placeholder");
            return Source.REMOVE;
        });
    }

    private static string strip_desktop_suffix (string id) {
        if (id.ascii_down ().has_suffix (".desktop")) {
            return id.slice (0, id.length - 8);
        }
        return id;
    }

    private bool app_id_matches (string candidate) {
        string my_app_id = app.app_info.get_id () ?? "";
        if (candidate == "" || my_app_id == "") {
            return false;
        }
        return strip_desktop_suffix (candidate).ascii_casecmp (strip_desktop_suffix (my_app_id)) == 0;
    }

    private void update_crisp_icon () {
        if (image == null) {
            return;
        }
        int sz = icon_size > 0 ? icon_size : ICON_SIZE;
        int oversample_scale = int.max (2, get_scale_factor () * 2);
        var display = Gdk.Display.get_default ();
        if (display == null) {
            return;
        }
        var theme = Gtk.IconTheme.get_for_display (display);
        var icon = app.app_info.get_icon ();
        GLib.Icon resolved = (icon != null && theme.has_gicon (icon))
            ? icon
            : new ThemedIcon ("application-default-icon");

        var paintable = theme.lookup_by_gicon (
            resolved,
            sz,
            oversample_scale,
            get_direction (),
            (Gtk.IconLookupFlags) 0
        );
        if (paintable != null) {
            image.set_from_paintable (paintable);
            image.pixel_size = sz;
        } else {
            image.gicon = resolved;
        }
    }

    private void disconnect_launcher_signals () {
        clear_pull_release_wait ();
        if (icon_theme_changed_id != 0) {
            var display = Gdk.Display.get_default ();
            if (display != null) {
                var theme = Gtk.IconTheme.get_for_display (display);
                if (SignalHandler.is_connected (theme, icon_theme_changed_id)) {
                    SignalHandler.disconnect (theme, icon_theme_changed_id);
                }
            }
            icon_theme_changed_id = 0;
        }
        unowned var ws = WindowSystem.get_default ();
        if (drag_pulled_handler_id != 0) {
            if (SignalHandler.is_connected (ws, drag_pulled_handler_id)) {
                SignalHandler.disconnect (ws, drag_pulled_handler_id);
            }
            drag_pulled_handler_id = 0;
        }
        if (drag_released_handler_id != 0) {
            if (SignalHandler.is_connected (ws, drag_released_handler_id)) {
                SignalHandler.disconnect (ws, drag_released_handler_id);
            }
            drag_released_handler_id = 0;
        }
        if (dismiss_popovers_handler_id != 0) {
            if (SignalHandler.is_connected (ws, dismiss_popovers_handler_id)) {
                SignalHandler.disconnect (ws, dismiss_popovers_handler_id);
            }
            dismiss_popovers_handler_id = 0;
        }
    }

    /**
     * {@inheritDoc}
     */
    public override void cleanup () {
        disconnect_launcher_signals ();
        base.cleanup ();
        bounce_down = null;
        bounce_up = null;
        shake = null;
        current_count_binding.unbind ();
        remove_dnd_cycle ();
    }

    private void on_click_released (int n_press, double x, double y) {
        if (moving) {
            return;
        }

        var current_event = gesture_click.get_current_event ();
        if (current_event == null) {
            return;
        }

        var event_display = current_event.get_display ();
        var context = event_display.get_app_launch_context ();
        context.set_timestamp (gesture_click.get_current_event_time ());

        var release_state = gesture_click.get_current_event_state ();
        bool shift_held = shift_on_press || ((release_state & Gdk.ModifierType.SHIFT_MASK) != 0);
        bool any_modifier_held = modifier_on_press || ((release_state & CLICK_MODIFIER_MASK) != 0);
        uint64 press_focused_uid = focused_uid_on_press;
        shift_on_press = false;
        modifier_on_press = false;
        focused_uid_on_press = 0;

        switch (gesture_click.get_current_button ()) {
            case Gdk.BUTTON_PRIMARY:
                if (shift_held) {
                    app.launch_forced_new_instance (context);
                } else if (!any_modifier_held && DockSettings.get_default ().dock_click_minimize) {
                    uint64 minimize_uid = resolve_click_minimize_uid (press_focused_uid);
                    if (minimize_uid != 0) {
                        popover_tooltip.popdown ();
                        WindowSystem.get_default ().clear_last_focused_if (minimize_uid);
                        int target_x, target_y, target_icon_size;
                        bool has_target = compute_genie_target (out target_x, out target_y, out target_icon_size);
                        WindowSystem.get_default ().minimize_window.begin (
                            minimize_uid,
                            target_x,
                            target_y,
                            target_icon_size,
                            has_target
                        );
                    } else {
                        app.launch (context);
                    }
                } else {
                    app.launch (context);
                }
                break;
            case Gdk.BUTTON_MIDDLE:
                if (!app.launch_forced_new_instance (context)) {
                    animate_shake ();
                    event_display.beep ();
                }
                break;
            case Gdk.BUTTON_SECONDARY:
                popover_menu.popup ();
                popover_tooltip.popdown ();
                break;
        }
    }

    private uint64 find_focused_foreground_uid () {
        if (app.windows.length == 0) {
            return 0;
        }

        unowned var ws = WindowSystem.get_default ();
        int active_ws = ws.active_workspace;
        for (uint i = 0; i < app.windows.length; i++) {
            var win = app.windows[i];
            if (win.has_focus && !win.is_hidden && (win.workspace_index == active_ws || win.on_all_workspaces)) {
                return win.uid;
            }
        }

        // On X11, clicking the Dock can briefly clear has_focus on the active window before
        // GestureClick.pressed fires. Fall back to WindowSystem.last_focused_uid when no
        // other application window currently holds focus.
        if (ws.last_focused_uid != 0 && !ws.has_any_focused_window ()) {
            for (uint i = 0; i < app.windows.length; i++) {
                var win = app.windows[i];
                if (win.uid == ws.last_focused_uid && !win.is_hidden &&
                    (win.workspace_index == active_ws || win.on_all_workspaces)) {
                    return win.uid;
                }
            }
        }
        return 0;
    }

    private uint64 resolve_click_minimize_uid (uint64 press_focused_uid) {
        uint64 current_focused = find_focused_foreground_uid ();
        if (current_focused != 0) {
            return current_focused;
        }

        if (press_focused_uid != 0) {
            int active_ws = WindowSystem.get_default ().active_workspace;
            for (uint i = 0; i < app.windows.length; i++) {
                var win = app.windows[i];
                if (win.uid == press_focused_uid && !win.is_hidden &&
                    (win.workspace_index == active_ws || win.on_all_workspaces)) {
                    return win.uid;
                }
            }
        }

        return 0;
    }

    private bool compute_genie_target (out int target_x, out int target_y, out int target_icon_size) {
        target_x = 0;
        target_y = 0;
        target_icon_size = (icon_size > 0 ? icon_size : ICON_SIZE).clamp (24, 128);

        var root_widget = get_root () as Gtk.Widget;
        var root_window = get_root () as Gtk.Window;
        if (root_widget == null || root_window == null) {
            return false;
        }

        var display = root_window.get_display ();
        if (display == null) {
            return false;
        }

        var surface = root_window.get_surface ();
        var monitor = (surface != null) ? display.get_monitor_at_surface (surface) : null;
        if (monitor == null) {
            var monitors = display.get_monitors ();
            if (monitors.get_n_items () > 0) {
                monitor = (Gdk.Monitor) monitors.get_item (0);
            }
        }
        if (monitor == null) {
            return false;
        }

        Graphene.Rect bounds;
        if (!bin.compute_bounds (root_widget, out bounds)) {
            if (!compute_bounds (root_widget, out bounds)) {
                return false;
            }
        }

        var mon_geom = monitor.get_geometry ();
        int dock_left = mon_geom.x + (mon_geom.width - root_window.get_width ()) / 2;
        int dock_top = mon_geom.y + mon_geom.height - root_window.get_height ();

        target_x = (int) Math.round (dock_left + bounds.origin.x + bounds.size.width * 0.5);
        target_y = (int) Math.round (dock_top + bounds.origin.y + bounds.size.height * 0.5);

        int measured_w = bin.get_width ();
        if (measured_w <= 0) {
            measured_w = (int) Math.round (bounds.size.width);
        }
        target_icon_size = (measured_w > 0 ? measured_w : target_icon_size).clamp (24, 128);
        return true;
    }

    private void animate_launch () {
        if (bounce_up.state == PLAYING || bounce_down.state == PLAYING) {
            return;
        }

        bounce_up.value_to = -0.5 * overlay.get_height ();
        bounce_down.value_from = bounce_up.value_to;

        bounce_up.play ();
    }

    private void animate_shake () {
        if (shake.state == PLAYING) {
            return;
        }

        shake.value_to = -0.1 * overlay.get_width ();
        shake.play ();

        int repeat_count = 0;
        ulong iterate = 0;
        iterate = shake.done.connect (() => {
            if (repeat_count == 4) {
                disconnect (iterate);
                return;
            }

            shake.value_to *= -1;
            shake.play ();
            repeat_count++;
        });
    }

    private void update_tooltip () {
        string[] accels = {};
        var index = (int) current_pos / ItemManager.get_launcher_size ();
        if (index < 9) {
            accels = keybinding_settings.get_strv ("launch-dock-%i".printf (index + 1));
        }

        tooltip_text = Granite.markup_accel_tooltip (
            accels,
            app.app_info.get_display_name ()
        );
    }

    protected override void on_edit_drag_mode_promoted () {
        if (dragging_pull) {
            dragging_pull = false;
            WindowSystem.get_default ().end_dock_icon_drag.begin ();
        }
    }

    protected override void drag_started (ImmediateDragSource source, Gdk.Drag drag) {
        clear_pull_release_wait ();
        pulled_to_window = false;
        dragging_pull = false;
        last_pull_drag_end_us = 0;

        if (!edit_drag_mode && DockSettings.get_default ().dock_pull_to_window) {
            dragging_pull = true;
            string app_id = app.app_info.get_id () ?? "";
            uint64 preferred_uid = (app.windows.length > 0) ? app.windows[0].uid : 0;
            WindowSystem.get_default ().begin_dock_icon_drag.begin (app_id, preferred_uid);
        }
    }

    protected override void drag_ended () {
        if (dragging_pull) {
            dragging_pull = false;
            last_pull_drag_end_us = GLib.get_monotonic_time ();
            WindowSystem.get_default ().end_dock_icon_drag.begin ();
        }
        pulled_to_window = false;
    }

    private void on_dock_icon_drag_pulled (string app_id, uint64 uid, int cursor_x, int cursor_y) {
        bool within_grace = (last_pull_drag_end_us > 0) &&
            ((GLib.get_monotonic_time () - last_pull_drag_end_us) < 400 * 1000);
        if (!dragging_pull && !within_grace) {
            return;
        }

        if (!app_id_matches (app_id)) {
            return;
        }

        pulled_to_window = true;
        dragging_pull = false;
        last_pull_drag_end_us = 0;
        awaiting_pull_release = true;
        add_css_class ("pull-placeholder");
        arm_pull_release_failsafe ();

        if (drag_source != null) {
            drag_source.cancel_drag ();
        }
    }

    private void on_dock_icon_drag_released (string app_id, uint64 uid, int drop_x, int drop_y) {
        if (!awaiting_pull_release && !dragging_pull) {
            return;
        }

        if (!app_id_matches (app_id)) {
            return;
        }

        clear_pull_release_wait ();
        dragging_pull = false;
        last_pull_drag_end_us = 0;

        // drop_x < 0 && drop_y < 0 signals cancel-back-to-dock (do not launch)
        if (drop_x < 0 && drop_y < 0) {
            return;
        }

        if (uid == 0) {
            var display = Gdk.Display.get_default ();
            if (display != null) {
                var context = display.get_app_launch_context ();
                context.set_timestamp (Gdk.CURRENT_TIME);
                app.launch (context);
            }
        }
    }

    protected override bool drag_cancelled (Gdk.Drag drag, Gdk.DragCancelReason reason) {
        if (dragging_pull) {
            dragging_pull = false;
            last_pull_drag_end_us = GLib.get_monotonic_time ();
            WindowSystem.get_default ().end_dock_icon_drag.begin ();
        }

        if (!edit_drag_mode) {
            if (pulled_to_window) {
                pulled_to_window = false;
                return true;
            }

            // Plain drag without Ctrl/Shift/Alt never unpins or poofs pinned apps.
            // Return false so GTK4 always runs its clean standard cancel teardown.
            return false;
        }

        if (app.pinned && reason == NO_TARGET) {
            var popover = new PoofPopover ();

            unowned var window = (MainWindow) get_root ();
            popover.set_parent (window);
            unowned var surface = window.get_surface ();

            double x, y;
            surface.get_device_position (drag.device, out x, out y, null);

            var rect = Gdk.Rectangle () {
                x = (int) x,
                y = (int) y
            };

            popover.set_pointing_to (rect);
            // 50 and -13 position the popover in a way that the cursor is in the top left corner.
            // (TODO: I got this with trial and error and I very much doubt that will be the same everywhere
            // and at different scalings so it needs testing.)
            // Although the drag_offset is also measured from the top left corner it works
            // the other way round (i.e it moves the cursor not the surface)
            // than set_offset so we put a - in front.
            popover.set_offset (
                50 - (drag_offset_x * (popover.width_request / ICON_SIZE)),
                -13 - (drag_offset_y * (popover.height_request / ICON_SIZE))
            );
            popover.popup ();
            popover.start_animation ();

            app.pinned = false;
            flagged_for_removal = true;

            return true;
        } else {
            return base.drag_cancelled (drag, reason);
        }
    }

    private void queue_dnd_cycle () {
        // This fixes an X11 bug where the cycling through all open windows of the app
        // is triggered while rearranging the app icons in the dock via drag and drop.
        if (moving) {
            return;
        }

        queue_dnd_cycle_id = Timeout.add (DND_TIMEOUT, () => {
            app.next_window.begin (false);
            return Source.CONTINUE;
        });
    }

    private void remove_dnd_cycle () {
        if (queue_dnd_cycle_id > 0) {
            Source.remove (queue_dnd_cycle_id);
            queue_dnd_cycle_id = 0;
        }
    }

    private void update_badge_revealed () {
        badge_fade.skip ();
        badge_scale.skip ();

        // Avoid a stutter at the beginning
        badge.opacity = 0;

        if (app.count_visible && (notify_settings == null || !notify_settings.get_boolean ("do-not-disturb"))) {
            badge_fade.duration = Granite.TRANSITION_DURATION_OPEN;
            badge_fade.reverse = false;

            badge_scale.duration = Granite.TRANSITION_DURATION_OPEN;
            badge_scale.easing = EASE_OUT_BACK;
            badge_scale.reverse = false;
        } else {
            badge_fade.duration = Granite.TRANSITION_DURATION_CLOSE;
            badge_fade.reverse = true;

            badge_scale.duration = Granite.TRANSITION_DURATION_CLOSE;
            badge_scale.easing = EASE_OUT_QUAD;
            badge_scale.reverse = true;
        }

        badge_fade.play ();
        badge_scale.play ();
    }

    private void update_progress_revealer () {
        progress_revealer.reveal_child = app.progress_visible;

        // See comment above and https://github.com/elementary/dock/issues/279
        if (progress_revealer.reveal_child && progress_revealer.child == null) {
            var progress_bar = new Gtk.ProgressBar () {
                valign = END
            };
            app.bind_property ("progress", progress_bar, "fraction", SYNC_CREATE);

            progress_revealer.child = progress_bar;
        }
    }

    private void update_running_menu () {
        if (running_section == null) {
            return;
        }
        running_section.remove_all ();
        if (app.running || app.running_in_tray) {
            running_section.append (app.get_close_label (), App.ACTION_PREFIX + App.CLOSE_ACTION);
        }
    }

    private void update_active_state () {
        if (!app.running && !app.running_in_tray) {
            state = HIDDEN;
            multiple_windows_open = false;
        } else if (!app.running) {
            state = State.ACTIVE;
            multiple_windows_open = false;
        } else {
            state = app.running_on_active_workspace ? State.ACTIVE : State.INACTIVE;
            multiple_windows_open = app.windows.length > 1;
        }
    }
}
