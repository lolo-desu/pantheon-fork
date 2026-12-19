/*
 * Copyright 2022-2026 elementary, Inc. <https://elementary.io>
 * Copyright 2022 Corentin Noël <tintou@noel.tf>
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

[DBus (name="org.pantheon.gala.DesktopIntegration")]
public class Gala.DesktopIntegration : GLib.Object {
    public struct RunningApplication {
        string app_id;
        GLib.HashTable<unowned string, Variant> details;
    }

    public struct Window {
        uint64 uid;
        GLib.HashTable<unowned string, Variant> properties;
    }

    public uint version { get; default = 1; }
    public signal void running_applications_changed ();
    public signal void windows_changed ();
    public signal void active_workspace_changed ();
    public signal void workspace_removed (int index);
    public signal void dock_icon_drag_pulled (string app_id, uint64 uid, int cursor_x, int cursor_y);
    public signal void dock_icon_drag_released (string app_id, uint64 uid, int drop_x, int drop_y);
    public signal void dock_dismiss_popovers ();

    private const uint DOCK_DRAG_FAILSAFE_TIMEOUT_SECONDS = 20;
    private const int DOCK_DRAG_PULL_THRESHOLD_PX = 84;
    private const int DOCK_DRAG_CORNER_W_PX = 120;
    private const int DOCK_DRAG_CORNER_H_PX = 120;
    private const int DOCK_DRAG_EDGE_BAND_PX = 28;
    private const int DOCK_DRAG_CANCEL_BOTTOM_BAND_PX = 112;
    private const int DOCK_DRAG_SNAP_PREVIEW_INSET_PX = 6;
    private const uint DOCK_DRAG_RELEASE_POLL_MS = 16;
    private const int DROP_WINDOW_MARGIN_PX = 24;

    private unowned WindowManagerGala wm;
    private WindowOverview window_overview;
    private GLib.HashTable<Meta.Window, int64?> time_appeared_on_workspace;

    private ulong dock_drag_cursor_handler_id = 0;
    private ulong dock_drag_stage_event_handler_id = 0;
    private uint dock_drag_release_poll_id = 0;
    private uint dock_drag_timeout_id = 0;
    private string? dock_drag_app_id = null;
    private uint64 dock_drag_preferred_uid = 0;
    private Graphene.Point dock_drag_start_pos = {};
    private float dock_drag_threshold = DOCK_DRAG_PULL_THRESHOLD_PX;
    private DockPullPreviewActor? dock_drag_preview = null;

    private static unowned DesktopIntegration? active_instance = null;

    [DBus (visible = false)]
    internal static void request_dock_dismiss_popovers () {
        if (active_instance != null) {
            active_instance.dock_dismiss_popovers ();
        }
    }

    public DesktopIntegration (WindowManagerGala wm, WindowOverview window_overview) {
        active_instance = this;
        this.wm = wm;
        this.window_overview = window_overview;
        time_appeared_on_workspace = new GLib.HashTable<Meta.Window, int64?> (GLib.direct_hash, GLib.direct_equal);

        wm.window_tracker.windows_changed.connect (() => {
            running_applications_changed ();
            windows_changed ();
        });

        unowned var display = wm.get_display ();
        unowned var workspace_manager = display.get_workspace_manager ();

        workspace_manager.active_workspace_changed.connect (() => active_workspace_changed ());
        workspace_manager.workspaces_reordered.connect (() => windows_changed ());
        workspace_manager.workspace_added.connect (() => windows_changed ());
        workspace_manager.workspace_removed.connect ((index) => {
            workspace_removed (index);
            windows_changed ();
        });

        // TODO: figure out if there's a better way to handle ws rearrangement
        display.window_created.connect ((window) => {
            time_appeared_on_workspace[window] = GLib.get_monotonic_time ();

            window.workspace_changed.connect ((_window) => {
                time_appeared_on_workspace[_window] = GLib.get_monotonic_time ();
                windows_changed ();
            });

            window.unmanaging.connect ((_window) => {
                time_appeared_on_workspace.remove (_window);
            });
        });
    }

    ~DesktopIntegration () {
        if (active_instance == this) {
            active_instance = null;
        }
        cleanup_dock_icon_drag (true);
    }

    private unowned Meta.CursorTracker? get_cursor_tracker () {
        unowned var display = wm.get_display ();
        if (display == null) {
            return null;
        }

#if HAS_MUTTER48
        unowned var compositor = display.get_compositor ();
        if (compositor == null) {
            return null;
        }

        return compositor.get_backend ().get_cursor_tracker ();
#else
        return display.get_cursor_tracker ();
#endif
    }

    private static string strip_desktop_suffix (string id) {
        if (id.ascii_down ().has_suffix (".desktop")) {
            return id.slice (0, id.length - 8);
        }

        return id;
    }

    private static bool app_id_matches (string? candidate, string target_id) {
        if (candidate == null || candidate == "" || target_id == "") {
            return false;
        }

        return strip_desktop_suffix (candidate).ascii_casecmp (strip_desktop_suffix (target_id)) == 0;
    }

    private void cleanup_dock_icon_drag (bool dismiss_preview = true) {
        if (dock_drag_cursor_handler_id != 0) {
            unowned var cursor_tracker = get_cursor_tracker ();
            if (cursor_tracker != null) {
                cursor_tracker.disconnect (dock_drag_cursor_handler_id);
            }
            dock_drag_cursor_handler_id = 0;
        }

        if (dock_drag_stage_event_handler_id != 0) {
            if (wm.stage != null && SignalHandler.is_connected (wm.stage, dock_drag_stage_event_handler_id)) {
                SignalHandler.disconnect (wm.stage, dock_drag_stage_event_handler_id);
            }
            dock_drag_stage_event_handler_id = 0;
        }

        if (dock_drag_release_poll_id != 0) {
            Source.remove (dock_drag_release_poll_id);
            dock_drag_release_poll_id = 0;
        }

        if (dock_drag_timeout_id != 0) {
            Source.remove (dock_drag_timeout_id);
            dock_drag_timeout_id = 0;
        }

        if (dismiss_preview && dock_drag_preview != null) {
            var preview = dock_drag_preview;
            dock_drag_preview = null;
            preview.play_cancel_collapse ();
        }

        dock_drag_app_id = null;
        dock_drag_preferred_uid = 0;
    }

    private Meta.Window? resolve_dock_drag_target (string app_id, uint64 preferred_uid) {
        unowned var display = wm.get_display ();
        unowned var active_workspace = display.get_workspace_manager ().get_active_workspace ();
        unowned var shell_clients = ShellClientsManager.get_instance ();

        if (preferred_uid != 0) {
            foreach (weak Meta.Window window in display.list_all_windows ()) {
                if (window.get_id () != preferred_uid) {
                    continue;
                }

                if (shell_clients != null && shell_clients.is_shell_window (window)) {
                    break;
                }

                if (is_eligible_window (window)) {
                    return window;
                }
                break;
            }
        }

        if (app_id == "") {
            return null;
        }

        unowned var app_system = Gala.AppSystem.get_default ();
        unowned var app = app_system.lookup_app (app_id);
        if (app == null && !app_id.ascii_down ().has_suffix (".desktop")) {
            app = app_system.lookup_app (app_id + ".desktop");
        }

        if (app != null) {
            var mru = get_mru_eligible_window (app);
            if (mru != null) {
                return mru;
            }
        }

        Meta.Window? best = null;
        uint32 best_time = 0;

        foreach (weak Meta.Window window in display.list_all_windows ()) {
            if (!is_eligible_window (window)) {
                continue;
            }

            if (shell_clients != null && shell_clients.is_shell_window (window)) {
                continue;
            }

            bool matched = false;
            if (wm.window_tracker != null) {
                var tracked_app = wm.window_tracker.get_app_for_window (window);
                if (tracked_app != null && app_id_matches (tracked_app.id, app_id)) {
                    matched = true;
                }
            }

            if (!matched && (
                app_id_matches (window.get_gtk_application_id (), app_id) ||
                app_id_matches (window.get_sandboxed_app_id (), app_id) ||
                app_id_matches (window.get_wm_class (), app_id) ||
                app_id_matches (window.get_wm_class_instance (), app_id)
            )) {
                matched = true;
            }

            if (!matched) {
                continue;
            }

            var user_time = window.get_user_time ();
            if (best == null ||
                user_time > best_time ||
                (user_time == best_time &&
                    window.located_on_workspace (active_workspace) &&
                    !best.located_on_workspace (active_workspace))
            ) {
                best = window;
                best_time = user_time;
            }
        }

        return best;
    }

    private int resolve_monitor_for_point (float px, float py) {
        unowned var display = wm.get_display ();
        int mon_idx = display.get_monitor_index_for_rect ({
            (int) Math.roundf (px),
            (int) Math.roundf (py),
            1,
            1
        });
        if (mon_idx < 0) {
            int n_monitors = display.get_n_monitors ();
            int best_idx = -1;
            double best_dist = double.MAX;
            for (int i = 0; i < n_monitors; i++) {
                var g = display.get_monitor_geometry (i);
                double cx = ((double) px).clamp ((double) g.x, (double) (g.x + g.width));
                double cy = ((double) py).clamp ((double) g.y, (double) (g.y + g.height));
                double dx = (double) px - cx;
                double dy = (double) py - cy;
                double dist = dx * dx + dy * dy;
                if (dist < best_dist) {
                    best_dist = dist;
                    best_idx = i;
                }
            }
            mon_idx = best_idx;
        }
        if (mon_idx < 0) {
            mon_idx = display.get_current_monitor ();
        }
        if (mon_idx < 0) {
            mon_idx = display.get_primary_monitor ();
        }
        return mon_idx;
    }

    private void evaluate_dock_drag_zone (
        float cursor_x,
        float cursor_y,
        out int mon_idx,
        out float ui_scale,
        out Mtk.Rectangle work_area,
        out DockPullSnapZone snap_zone,
        out Mtk.Rectangle snap_rect,
        out bool in_cancel_zone
    ) {
        unowned var display = wm.get_display ();
        mon_idx = resolve_monitor_for_point (cursor_x, cursor_y);

        var mon = display.get_monitor_geometry (mon_idx);
        unowned var active_ws = display.get_workspace_manager ().get_active_workspace ();
        work_area = active_ws != null
            ? active_ws.get_work_area_for_monitor (mon_idx)
            : mon;
        if (work_area.width <= 0 || work_area.height <= 0) {
            work_area = mon;
        }

        ui_scale = mon_idx >= 0
            ? Utils.get_ui_scaling_factor (display, mon_idx)
            : 1.0f;

        int corner_w = int.min (Utils.scale_to_int (DOCK_DRAG_CORNER_W_PX, ui_scale), mon.width / 4);
        int corner_h = int.min (Utils.scale_to_int (DOCK_DRAG_CORNER_H_PX, ui_scale), mon.height / 4);
        int edge_band = Utils.scale_to_int (DOCK_DRAG_EDGE_BAND_PX, ui_scale);
        int cancel_bottom_band = Utils.scale_to_int (DOCK_DRAG_CANCEL_BOTTOM_BAND_PX, ui_scale);

        int half_w = work_area.width / 2;
        int right_w = work_area.width - half_w;
        int half_h = work_area.height / 2;
        int bottom_h = work_area.height - half_h;

        in_cancel_zone = false;
        snap_zone = DockPullSnapZone.NONE;
        snap_rect = {};

        // Priority order: Corners BEFORE Edges, and Bottom-Center Cancel ONLY between corners
        if (cursor_x <= (float) (mon.x + corner_w) && cursor_y <= (float) (mon.y + corner_h)) {
            snap_zone = DockPullSnapZone.TOP_LEFT;
            snap_rect = { work_area.x, work_area.y, half_w, half_h };
        } else if (cursor_x >= (float) (mon.x + mon.width - corner_w) && cursor_y <= (float) (mon.y + corner_h)) {
            snap_zone = DockPullSnapZone.TOP_RIGHT;
            snap_rect = { work_area.x + half_w, work_area.y, right_w, half_h };
        } else if (cursor_x <= (float) (mon.x + corner_w) && cursor_y >= (float) (mon.y + mon.height - corner_h)) {
            snap_zone = DockPullSnapZone.BOTTOM_LEFT;
            snap_rect = { work_area.x, work_area.y + half_h, half_w, bottom_h };
        } else if (cursor_x >= (float) (mon.x + mon.width - corner_w) && cursor_y >= (float) (mon.y + mon.height - corner_h)) {
            snap_zone = DockPullSnapZone.BOTTOM_RIGHT;
            snap_rect = { work_area.x + half_w, work_area.y + half_h, right_w, bottom_h };
        } else if (
            (cursor_y >= (float) (mon.y + mon.height - cancel_bottom_band) ||
             cursor_y >= (dock_drag_start_pos.y - 16.0f * ui_scale)) &&
            cursor_x > (float) (mon.x + corner_w) &&
            cursor_x < (float) (mon.x + mon.width - corner_w)
        ) {
            in_cancel_zone = true;
        } else if (cursor_y <= (float) (work_area.y + edge_band)) {
            snap_zone = DockPullSnapZone.MAXIMIZE;
            snap_rect = work_area;
        } else if (cursor_x <= (float) (mon.x + edge_band)) {
            snap_zone = DockPullSnapZone.LEFT;
            snap_rect = { work_area.x, work_area.y, half_w, work_area.height };
        } else if (cursor_x >= (float) (mon.x + mon.width - edge_band)) {
            snap_zone = DockPullSnapZone.RIGHT;
            snap_rect = { work_area.x + half_w, work_area.y, right_w, work_area.height };
        }
    }

    private static Mtk.Rectangle inset_snap_preview_rect (Mtk.Rectangle snap_rect, float ui_scale) {
        int inset = Utils.scale_to_int (DOCK_DRAG_SNAP_PREVIEW_INSET_PX, ui_scale);
        return {
            snap_rect.x + inset,
            snap_rect.y + inset,
            int.max (64, snap_rect.width - inset * 2),
            int.max (48, snap_rect.height - inset * 2)
        };
    }

    private void raise_dock_drag_preview () {
        if (dock_drag_preview == null) {
            return;
        }
        unowned var parent = dock_drag_preview.get_parent ();
        if (parent != null) {
            parent.set_child_above_sibling (dock_drag_preview, null);
        }
        if (wm.ui_group != null && wm.stage != null && wm.ui_group.get_parent () == wm.stage) {
            wm.stage.set_child_above_sibling (wm.ui_group, null);
        }
    }

    private void update_preview_for_cursor (float cursor_x, float cursor_y) {
        if (dock_drag_preview == null) {
            return;
        }

        raise_dock_drag_preview ();
        dock_drag_preview.update_cursor_position (cursor_x, cursor_y);

        int mon_idx;
        float ui_scale;
        Mtk.Rectangle work_area;
        DockPullSnapZone snap_zone;
        Mtk.Rectangle snap_rect;
        bool in_cancel;
        evaluate_dock_drag_zone (
            cursor_x,
            cursor_y,
            out mon_idx,
            out ui_scale,
            out work_area,
            out snap_zone,
            out snap_rect,
            out in_cancel
        );

        if (snap_zone != DockPullSnapZone.NONE) {
            dock_drag_preview.set_cancel_zone_hint (false);
            dock_drag_preview.morph_to_rect (snap_zone, inset_snap_preview_rect (snap_rect, ui_scale));
        } else {
            dock_drag_preview.morph_to_floating ();
            dock_drag_preview.set_cancel_zone_hint (in_cancel);
        }
    }

    private Mtk.Rectangle compute_drop_window_rect (int mon_idx, float drop_x, float drop_y, float ui_scale) {
        unowned var display = wm.get_display ();
        unowned var active_ws = display.get_workspace_manager ().get_active_workspace ();
        Mtk.Rectangle work_area = active_ws != null
            ? active_ws.get_work_area_for_monitor (mon_idx)
            : display.get_monitor_geometry (mon_idx);

        if (work_area.width <= 0 || work_area.height <= 0) {
            work_area = display.get_monitor_geometry (mon_idx);
        }

        int margin = Utils.scale_to_int (DROP_WINDOW_MARGIN_PX, ui_scale);
        double min_w = 720.0 * ui_scale;
        double max_w = 1440.0 * ui_scale;
        double min_h = 480.0 * ui_scale;
        double max_h = 920.0 * ui_scale;

        int max_avail_w = int.max (240, work_area.width - margin * 2);
        int max_avail_h = int.max (180, work_area.height - margin * 2);

        int clamped_min_w = int.min ((int) Math.round (min_w), max_avail_w);
        int clamped_min_h = int.min ((int) Math.round (min_h), max_avail_h);

        int target_w = ((int) Math.round (((double) work_area.width * 0.62).clamp (min_w, max_w)))
            .clamp (clamped_min_w, max_avail_w);
        int target_h = ((int) Math.round (((double) work_area.height * 0.68).clamp (min_h, max_h)))
            .clamp (clamped_min_h, max_avail_h);

        int min_x = work_area.x + margin;
        int max_x = int.max (min_x, work_area.x + work_area.width - margin - target_w);
        int min_y = work_area.y + margin;
        int max_y = int.max (min_y, work_area.y + work_area.height - margin - target_h);

        int target_x = ((int) Math.round (drop_x) - target_w / 2).clamp (min_x, max_x);
        int target_y = ((int) Math.round (drop_y) - target_h / 2).clamp (min_y, max_y);

        return { target_x, target_y, target_w, target_h };
    }

    private void prepare_window_workspace (Meta.Window window) {
        unowned var multitasking_view = wm.multitasking_view;
        if (multitasking_view != null && multitasking_view.opened) {
            multitasking_view.close ();
        }

        unowned var active_ws = wm.get_display ().get_workspace_manager ().get_active_workspace ();
        if (!window.is_on_all_workspaces () &&
            active_ws != null &&
            window.get_workspace () != active_ws
        ) {
            window.change_workspace (active_ws);
        }
    }

    private void prepare_and_emerge_window (Meta.Window window, float x, float y, bool continue_drag = false) {
        prepare_window_workspace (window);
        wm.emerge_window_from_point (window, x, y, continue_drag);
    }

    private void handle_dock_drag_release (Graphene.Point cur_pos) {
        var preview = dock_drag_preview;
        var app_id = dock_drag_app_id ?? "";
        var preferred_uid = dock_drag_preferred_uid;

        dock_drag_preview = null;
        cleanup_dock_icon_drag (false);

        if (preview == null) {
            return;
        }

        int mon_idx;
        float ui_scale;
        Mtk.Rectangle work_area;
        DockPullSnapZone snap_zone;
        Mtk.Rectangle snap_rect;
        bool in_cancel;
        evaluate_dock_drag_zone (
            cur_pos.x,
            cur_pos.y,
            out mon_idx,
            out ui_scale,
            out work_area,
            out snap_zone,
            out snap_rect,
            out in_cancel
        );

        if (in_cancel) {
            dock_icon_drag_released (app_id, 0, -1, -1);
            preview.play_cancel_collapse_to (dock_drag_start_pos.x, dock_drag_start_pos.y);
            return;
        }

        var preview_rect = preview.get_card_rect ();
        bool maximize = snap_zone == DockPullSnapZone.MAXIMIZE;
        bool snapped = snap_zone != DockPullSnapZone.NONE;
        Mtk.Rectangle target_rect = snapped
            ? snap_rect
            : compute_drop_window_rect (mon_idx, cur_pos.x, cur_pos.y, ui_scale);

        var target_window = resolve_dock_drag_target (app_id, preferred_uid);
        uint64 target_uid = target_window != null ? target_window.get_id () : 0;
        int drop_x = (int) Math.roundf (cur_pos.x);
        int drop_y = (int) Math.roundf (cur_pos.y);

        if (target_window != null) {
            dock_icon_drag_released (app_id, target_uid, drop_x, drop_y);
            prepare_window_workspace (target_window);
            wm.emerge_window_from_rect (
                target_window,
                preview_rect,
                target_rect,
                preview,
                maximize,
                snapped,
                mon_idx
            );
        } else {
            if (app_id != "") {
                wm.register_pending_emerge_rect (
                    app_id,
                    preview_rect,
                    target_rect,
                    preview,
                    maximize,
                    snapped,
                    mon_idx
                );
            } else {
                preview.play_cancel_collapse ();
            }
            dock_icon_drag_released (app_id, 0, drop_x, drop_y);
        }
    }

    private bool on_dock_drag_stage_event (Clutter.Event event) {
        if (dock_drag_preview == null) {
            return Clutter.EVENT_PROPAGATE;
        }

        if (event.get_type () == Clutter.EventType.BUTTON_RELEASE && event.get_button () == 1) {
            Graphene.Point cur_pos;
            unowned var cursor_tracker = get_cursor_tracker ();
            if (cursor_tracker != null) {
                cursor_tracker.get_pointer (out cur_pos, null);
            } else {
                float ex, ey;
                event.get_coords (out ex, out ey);
                cur_pos = Graphene.Point () { x = ex, y = ey };
            }
            handle_dock_drag_release (cur_pos);
        }

        return Clutter.EVENT_PROPAGATE;
    }

    private bool on_dock_drag_release_poll () {
        if (dock_drag_preview == null) {
            dock_drag_release_poll_id = 0;
            return Source.REMOVE;
        }

        unowned var cursor_tracker = get_cursor_tracker ();
        if (cursor_tracker == null) {
            dock_drag_release_poll_id = 0;
            cleanup_dock_icon_drag (true);
            return Source.REMOVE;
        }

        Graphene.Point cur_pos;
        Clutter.ModifierType mods;
        cursor_tracker.get_pointer (out cur_pos, out mods);

        if ((mods & Clutter.ModifierType.BUTTON1_MASK) == 0) {
            dock_drag_release_poll_id = 0;
            handle_dock_drag_release (cur_pos);
            return Source.REMOVE;
        }

        return Source.CONTINUE;
    }

    private void on_dock_drag_cursor_moved () {
        unowned var cursor_tracker = get_cursor_tracker ();
        if (cursor_tracker == null) {
            cleanup_dock_icon_drag (true);
            return;
        }

        Graphene.Point cur_pos;
        Clutter.ModifierType mods;
        cursor_tracker.get_pointer (out cur_pos, out mods);

        if (dock_drag_preview != null) {
            if ((mods & Clutter.ModifierType.BUTTON1_MASK) == 0) {
                handle_dock_drag_release (cur_pos);
                return;
            }

            update_preview_for_cursor (cur_pos.x, cur_pos.y);
            return;
        }

        if ((mods & Clutter.ModifierType.BUTTON1_MASK) == 0) {
            cleanup_dock_icon_drag (true);
            return;
        }

        if (dock_drag_start_pos.y - cur_pos.y >= dock_drag_threshold) {
            var app_id = dock_drag_app_id ?? "";
            var preferred_uid = dock_drag_preferred_uid;
            var target_window = resolve_dock_drag_target (app_id, preferred_uid);
            uint64 target_uid = target_window != null ? target_window.get_id () : 0;

            int mon_idx = resolve_monitor_for_point (cur_pos.x, cur_pos.y);
            unowned var display = wm.get_display ();
            var mon_geom = display.get_monitor_geometry (mon_idx);
            float ui_scale = mon_idx >= 0
                ? Utils.get_ui_scaling_factor (display, mon_idx)
                : 1.0f;

            dock_drag_preview = new DockPullPreviewActor (app_id, target_window, mon_geom, ui_scale);
            wm.ui_group.add_child (dock_drag_preview);
            raise_dock_drag_preview ();
            dock_drag_preview.update_cursor_position (cur_pos.x, cur_pos.y);
            dock_drag_preview.play_bloom ();
            update_preview_for_cursor (cur_pos.x, cur_pos.y);

            if (wm.stage != null) {
                dock_drag_stage_event_handler_id = wm.stage.captured_event.connect (on_dock_drag_stage_event);
            }
            dock_drag_release_poll_id = Timeout.add (DOCK_DRAG_RELEASE_POLL_MS, on_dock_drag_release_poll);

            dock_icon_drag_pulled (app_id, target_uid, (int) Math.roundf (cur_pos.x), (int) Math.roundf (cur_pos.y));
        }
    }

    public void begin_dock_icon_drag (string app_id, uint64 preferred_uid) throws GLib.DBusError, GLib.IOError {
        cleanup_dock_icon_drag (true);

        if (app_id == "" && preferred_uid == 0) {
            return;
        }

        unowned var cursor_tracker = get_cursor_tracker ();
        if (cursor_tracker == null) {
            return;
        }

        unowned var display = wm.get_display ();
        Graphene.Point start_pos;
        cursor_tracker.get_pointer (out start_pos, null);

        var monitor_index = display.get_current_monitor ();
        if (monitor_index < 0) {
            monitor_index = display.get_primary_monitor ();
        }
        // cursor_tracker.get_pointer() operates in stage coordinates:
        // - Under logical framebuffers (Mutter 50+ / scale-monitor-framebuffer), stage coords are
        //   already logical px and Utils.get_ui_scaling_factor() returns 1.0f (no double-scaling).
        // - Under physical framebuffers, Utils.get_ui_scaling_factor() returns the monitor scale.
        var ui_scale = monitor_index >= 0
            ? Utils.get_ui_scaling_factor (display, monitor_index)
            : 1.0f;
        dock_drag_start_pos = start_pos;
        dock_drag_threshold = (float) Utils.scale_to_int (DOCK_DRAG_PULL_THRESHOLD_PX, ui_scale);
        dock_drag_app_id = app_id;
        dock_drag_preferred_uid = preferred_uid;

        dock_drag_cursor_handler_id = cursor_tracker.position_invalidated.connect (on_dock_drag_cursor_moved);
        dock_drag_timeout_id = Timeout.add_seconds (DOCK_DRAG_FAILSAFE_TIMEOUT_SECONDS, () => {
            dock_drag_timeout_id = 0;
            cleanup_dock_icon_drag (true);
            return Source.REMOVE;
        });
    }

    public void end_dock_icon_drag () throws GLib.DBusError, GLib.IOError {
        if (dock_drag_preview != null) {
            unowned var cursor_tracker = get_cursor_tracker ();
            if (cursor_tracker != null) {
                Graphene.Point cur_pos;
                Clutter.ModifierType mods;
                cursor_tracker.get_pointer (out cur_pos, out mods);
                if ((mods & Clutter.ModifierType.BUTTON1_MASK) != 0) {
                    // Ignore GTK4 DragSource.cancel() teardown while pointer button is still held.
                    return;
                }
                handle_dock_drag_release (cur_pos);
                return;
            }
        }

        cleanup_dock_icon_drag (true);
    }

    public void emerge_window_from_point (uint64 uid, int x, int y) throws GLib.DBusError, GLib.IOError {
        var window = find_window_by_uid (uid);
        prepare_and_emerge_window (window, (float) x, (float) y);
    }

    public void close_window (uint64 uid) throws GLib.DBusError, GLib.IOError {
        var window = find_window_by_uid (uid);
        window.@delete (wm.get_display ().get_current_time ());
    }

    public void minimize_window (
        uint64 uid,
        int target_x,
        int target_y,
        int icon_size,
        bool has_target
    ) throws GLib.DBusError, GLib.IOError {
        var window = find_window_by_uid (uid);
        if (has_target) {
            wm.set_genie_target (window, (float) target_x, (float) target_y, (float) icon_size);
        } else {
            wm.clear_genie_target (window);
        }

        if (!window.minimized) {
            window.minimize ();
        }
    }

    public void set_dock_popover_blur (
        bool active,
        uint left,
        uint right,
        uint top,
        uint bottom,
        uint clip_radius
    ) throws GLib.DBusError, GLib.IOError {
        unowned var blur_manager = BlurManager.get_instance ();
        if (blur_manager != null) {
            blur_manager.set_dock_popover_blur (active, left, right, top, bottom, clip_radius);
        }
    }

    public void set_dock_popover_blur_opacity (double opacity) throws GLib.DBusError, GLib.IOError {
        unowned var blur_manager = BlurManager.get_instance ();
        if (blur_manager != null) {
            blur_manager.set_dock_popover_blur_opacity (opacity);
        }
    }

    public void set_wingpanel_blur (bool active) throws GLib.DBusError, GLib.IOError {
        unowned var blur_manager = BlurManager.get_instance ();
        if (blur_manager != null) {
            blur_manager.set_wingpanel_blur (active);
        }
    }

    public RunningApplication[] get_running_applications () throws GLib.DBusError, GLib.IOError {
        RunningApplication[] returned_apps = {};
        var apps = Gala.AppSystem.get_default ().get_running_apps ();
        foreach (unowned var app in apps) {
            returned_apps += RunningApplication () {
                app_id = app.id,
                details = new GLib.HashTable<unowned string, Variant> (str_hash, str_equal)
            };
        }

        return (owned) returned_apps;
    }

    private bool is_eligible_window (Meta.Window window) {
        if (window.is_override_redirect ()) {
            return false;
        }

        switch (window.get_window_type ()) {
            case Meta.WindowType.NORMAL:
            case Meta.WindowType.DIALOG:
            case Meta.WindowType.MODAL_DIALOG:
            case Meta.WindowType.UTILITY:
                return true;
            default:
                return false;
        }
    }

    public Window[] get_windows () throws GLib.DBusError, GLib.IOError {
        Window[] returned_windows = {};
        var apps = Gala.AppSystem.get_default ().get_running_apps ();
        foreach (unowned var app in apps) {
            foreach (weak Meta.Window window in app.get_windows ()) {
                if (!is_eligible_window (window)) {
                    continue;
                }

                var properties = new GLib.HashTable<unowned string, Variant> (str_hash, str_equal);
                var frame_rect = window.get_frame_rect ();
                unowned var title = window.get_title ();
                unowned var wm_class = window.get_wm_class ();
                unowned var sandboxed_app_id = window.get_sandboxed_app_id ();

                properties.insert ("app-id", new GLib.Variant.string (app.id));
                properties.insert ("client-type", new GLib.Variant.uint32 (window.get_client_type ()));
                properties.insert ("is-hidden", new GLib.Variant.boolean (window.is_hidden ()));
                properties.insert ("has-focus", new GLib.Variant.boolean (window.has_focus ()));
                properties.insert ("workspace-index", new GLib.Variant.int32 (window.get_workspace ().index ()));
                properties.insert ("on-all-workspaces", new GLib.Variant.boolean (window.on_all_workspaces));
                properties.insert ("width", new GLib.Variant.uint32 (frame_rect.width));
                properties.insert ("height", new GLib.Variant.uint32 (frame_rect.height));

                // These properties may not be available for all windows:
                if (title != null) {
                    properties.insert ("title", new GLib.Variant.string (title));
                }

                if (wm_class != null) {
                    properties.insert ("wm-class", new GLib.Variant.string (wm_class));
                }

                if (sandboxed_app_id != null) {
                    properties.insert ("sandboxed-app-id", new GLib.Variant.string (sandboxed_app_id));
                }

                if (window in time_appeared_on_workspace && time_appeared_on_workspace[window] != null) {
                    properties.insert ("time-appeared-on-workspace", new GLib.Variant.int64 (time_appeared_on_workspace[window]));
                }

                returned_windows += Window () {
                    uid = window.get_id (),
                    properties = properties
                };
            }
        }

        return (owned) returned_windows;
    }

    private Meta.Window find_window_by_uid (uint64 uid) throws IOError {
        var apps = Gala.AppSystem.get_default ().get_running_apps ();
        foreach (unowned var app in apps) {
            foreach (weak Meta.Window window in app.get_windows ()) {
                if (window.get_id () == uid) {
                    return window;
                }
            }
        }

        throw new IOError.NOT_FOUND ("Window with UID " + uid.to_string () + " not found");
    }

    public void focus_window (uint64 uid) throws GLib.DBusError, GLib.IOError {
        var window = find_window_by_uid (uid);
        unowned var multitasking_view = wm.multitasking_view;
        if (multitasking_view != null && multitasking_view.opened) {
            multitasking_view.activate_window (window);
            return;
        }

        if (!window.minimized && window.has_focus ()) {
            notify_already_focused (window);
        } else {
            if (window.minimized) {
                window.unminimize ();
            }
            var time = wm.get_display ().get_current_time ();
            unowned var ws = window.get_workspace ();
            if (ws != null) {
                ws.activate_with_focus (window, time);
            }
            window.activate (time);
        }
    }

    public void move_window_to_workspace (uint64 uid, int index) throws DBusError, IOError {
        var window = find_window_by_uid (uid);
        window.change_workspace_by_index (index, false);
    }

    public void activate_workspace (int index) throws GLib.DBusError, GLib.IOError {
        unowned var workspace = wm.get_display ().get_workspace_manager ().get_workspace_by_index (index);
        if (workspace == null) {
            throw new IOError.NOT_FOUND ("Workspace not found");
        }

        unowned var display = wm.get_display ();
        unowned var active_workspace_index = display.get_workspace_manager ().get_active_workspace_index ();
        if (active_workspace_index == index) {
            InternalUtils.bell_notify (display);
        } else {
            workspace.activate (display.get_current_time ());
        }
    }

    public int get_n_workspaces () throws GLib.DBusError, GLib.IOError {
        return wm.get_display ().get_workspace_manager ().n_workspaces;
    }

    public int get_active_workspace () throws GLib.DBusError, GLib.IOError {
        return wm.get_display ().get_workspace_manager ().get_active_workspace_index ();
    }

    private bool notifying = false;
    private void notify_already_focused (Meta.Window window) {
        if (notifying) {
            return;
        }

        unowned var display = wm.get_display ();

#if HAS_MUTTER49
        if (window.is_maximized () || !Meta.Prefs.get_gnome_animations ()) {
#else
        if (window.get_maximized () == BOTH || !Meta.Prefs.get_gnome_animations ()) {
#endif
            // If user has "Flash screen" enabled, make sure to respect it when shake animation is not played
            InternalUtils.bell_notify (display);
            return;
        }

        display.get_sound_player ().play_from_theme ("bell", _("Window has already focus"), null);

        notifying = true;

        var transition = new Clutter.KeyframeTransition ("translation-x") {
            repeat_count = 5,
            duration = 100,
            remove_on_complete = true
        };
        transition.set_from_value (0);
        transition.set_to_value (0);
        transition.set_key_frames ( { 0.5, -0.5 } );

        var offset = Utils.scale_to_int (15, Utils.get_ui_scaling_factor (display, window.get_monitor ()));
        transition.set_values ( { -offset, offset });

        transition.stopped.connect (() => {
            notifying = false;
#if HAS_MUTTER48
            wm.get_display ().get_compositor ().enable_unredirect ();
#else
            wm.get_display ().enable_unredirect ();
#endif
        });

#if HAS_MUTTER48
        display.get_compositor ().disable_unredirect ();
#else
        display.disable_unredirect ();
#endif

        ((Meta.WindowActor) window.get_compositor_private ()).add_transition ("notify-already-focused", transition);
    }

    private Meta.Window? get_mru_eligible_window (App app) {
        unowned var active_workspace = wm.get_display ().get_workspace_manager ().get_active_workspace ();
        Meta.Window? best = null;
        uint32 best_time = 0;

        foreach (weak Meta.Window window in app.get_windows ()) {
            if (!is_eligible_window (window)) {
                continue;
            }

            var user_time = window.get_user_time ();
            if (best == null ||
                user_time > best_time ||
                (user_time == best_time &&
                    window.located_on_workspace (active_workspace) &&
                    !best.located_on_workspace (active_workspace))
            ) {
                best = window;
                best_time = user_time;
            }
        }

        return best;
    }

    public void show_windows_for (string app_id) throws IOError, DBusError {
        App app;
        if ((app = AppSystem.get_default ().lookup_app (app_id)) == null) {
            throw new IOError.NOT_FOUND ("App not found");
        }

        unowned var multitasking_view = wm.multitasking_view;
        if (multitasking_view != null && multitasking_view.opened) {
            var target_window = get_mru_eligible_window (app);
            if (target_window != null) {
                multitasking_view.activate_window (target_window);
                return;
            }
        }

        uint64[] window_ids = {};
        foreach (var window in app.get_windows ()) {
            window_ids += window.get_id ();
        }

        var hints = new HashTable<string, Variant> (str_hash, str_equal);
        hints["windows"] = window_ids;

        window_overview.close ();
        window_overview.open (hints);
    }

    public void reorder_workspace (int index, int new_index) throws DBusError, IOError {
        unowned var workspace_manager = wm.get_display ().get_workspace_manager ();
        unowned var workspace = workspace_manager.get_workspace_by_index (index);

        if (workspace == null) {
            throw new IOError.NOT_FOUND ("Invalid index, workspace not found");
        }

        workspace_manager.reorder_workspace (workspace, new_index);
    }
}
