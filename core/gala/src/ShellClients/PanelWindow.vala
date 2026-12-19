/*
 * Copyright 2024-2025 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Authored by: Leonhard Kargl <leo.kargl@proton.me>
 */

public class Gala.PanelWindow : ShellWindow, RootTarget {
    // Logical px thresholds for TOP panel (Wingpanel) overlap auto-hide:
    // - Enter hidden state when a non-maximized, non-fullscreen window crosses > 4px into the panel.
    // - Exit hidden state when it retreats within 2px of panel_bottom (2px hysteresis avoids drag jitter).
    private const int TOP_OVERLAP_ENTER_THRESHOLD = 4;
    private const int TOP_OVERLAP_EXIT_THRESHOLD = 2;

    private static HashTable<Meta.Window, Meta.Strut?> window_struts = new HashTable<Meta.Window, Meta.Strut?> (null, null);

    public Clutter.Actor? actor { get { return (Clutter.Actor) window.get_compositor_private (); } }
    public WindowManager wm { get; construct; }
    public Pantheon.Desktop.Anchor anchor { get; construct set; }

    private Pantheon.Desktop.HideMode _hide_mode;
    public Pantheon.Desktop.HideMode hide_mode {
        get {
            return _hide_mode;
        }
        set {
            _hide_mode = value;

            if (value == NEVER) {
                make_exclusive ();
            } else {
                unmake_exclusive ();
            }
        }
    }

    public bool visible_in_multitasking_view { get; private set; default = false; }

    private GestureController user_gesture_controller;
    private HideTracker hide_tracker;
    private GestureController workspace_gesture_controller;
    private WorkspaceHideTracker workspace_hide_tracker;

    private int width = -1;
    private int height = -1;
    private bool starting = true;
    private bool unmanaged = false;
    private bool user_revealed = false;
    private bool workspace_wants_hide = true;
    private bool wingpanel_overlap_autohide = true;
    private GLib.GenericSet<unowned Meta.Workspace> top_overlap_workspaces = new GLib.GenericSet<unowned Meta.Workspace> (direct_hash, direct_equal);
    private FileMonitor? settings_dir_monitor = null;
    private string settings_file_path = "";
    private ulong ws_removed_prune_id = 0;

    internal bool is_user_revealed {
        get { return user_revealed; }
    }

    internal bool is_hiding_or_hidden () {
        return !user_revealed && (workspace_wants_hide || get_hidden_progress () >= 0.1);
    }

    public PanelWindow (WindowManager wm, Meta.Window window, Pantheon.Desktop.Anchor anchor) {
        Object (wm: wm, window: window, anchor: anchor);
    }

    construct {
        ulong window_created_id = window.display.window_created.connect (on_window_created);
        unowned var workspace_manager = window.display.get_workspace_manager ();

        window.unmanaging.connect (() => {
            unmanaged = true;
            if (window_created_id != 0) {
                SignalHandler.disconnect (window.display, window_created_id);
                window_created_id = 0;
            }
            if (ws_removed_prune_id != 0) {
                SignalHandler.disconnect (workspace_manager, ws_removed_prune_id);
                ws_removed_prune_id = 0;
            }
            if (settings_dir_monitor != null) {
                settings_dir_monitor.cancel ();
                settings_dir_monitor = null;
            }
            top_overlap_workspaces.remove_all ();

            if (window_struts.remove (window)) {
                update_struts ();
            }
        });

        notify["anchor"].connect (position_window);

        workspace_manager.workspace_added.connect (update_strut);
        workspace_manager.workspace_removed.connect (update_strut);
        ws_removed_prune_id = workspace_manager.workspace_removed.connect (prune_removed_workspaces);

        setup_pantheon_plus_settings ();

        window.size_changed.connect (update_strut);
        window.position_changed.connect (update_strut);
        notify["width"].connect (update_strut);
        notify["height"].connect (update_strut);

        user_gesture_controller = new GestureController (CUSTOM) {
            progress = 1.0
        };

        hide_tracker = new HideTracker (wm.get_display (), this);
        hide_tracker.hide.connect (hide);
        hide_tracker.show.connect (show);

        workspace_gesture_controller = new GestureController (CUSTOM) {
            progress = 1.0
        };

        workspace_hide_tracker = new WorkspaceHideTracker (window.display, update_overlap);
        workspace_hide_tracker.switching_workspace_progress_updated.connect ((value) => {
            workspace_wants_hide = value >= 0.5;
            workspace_gesture_controller.progress = value;
        });
        workspace_hide_tracker.window_state_changed_progress_updated.connect ((value) => {
            workspace_wants_hide = value >= 0.5;
            workspace_gesture_controller.goto (value);
        });

        window.size_changed.connect (update_target);
        notify["anchor"].connect (update_target);
        update_target ();

        add_gesture_controller (user_gesture_controller);
        add_gesture_controller (workspace_gesture_controller);

        var window_actor = (Meta.WindowActor) window.get_compositor_private ();

        window_actor.notify["width"].connect (update_clip);
        window_actor.notify["height"].connect (update_clip);
        window_actor.notify["translation-y"].connect (update_clip);
        notify["anchor"].connect (update_clip);
    }

    public Mtk.Rectangle get_custom_window_rect () {
        var window_rect = window.get_frame_rect ();

        if (width > 0) {
            window_rect.width = width;
        }

        if (height > 0) {
            window_rect.height = height;

            if (anchor == BOTTOM) {
                var geom = window.display.get_monitor_geometry (window.get_monitor ());
                window_rect.y = geom.y + geom.height - height;
            }
        }

        return window_rect;
    }

    public void set_size (int width, int height) {
        this.width = width;
        this.height = height;
        position_window ();
    }

    public void request_visible_in_multitasking_view () {
        visible_in_multitasking_view = true;
        actor.add_action (new DragDropAction (DESTINATION, "multitaskingview-window"));
    }

    public void animate_start () {
        starting = false;
        workspace_hide_tracker.recalculate_all_workspaces ();
    }

    protected override double get_hidden_progress () {
        var user_workspace_hidden_progress = double.min (
            user_gesture_controller.progress,
            workspace_gesture_controller.progress
        );

        if (visible_in_multitasking_view) {
            return double.min (user_workspace_hidden_progress, 1 - base.get_hidden_progress ());
        } else {
            return double.max (user_workspace_hidden_progress, base.get_hidden_progress ());
        }
    }

    public override void propagate (GestureTarget.UpdateType update_type, GestureAction action, double progress) {
        workspace_hide_tracker.update (update_type, action, progress);
        base.propagate (update_type, action, progress);
    }

    private void on_window_created (Meta.Window new_window) {
        ulong shown_id = 0;
        shown_id = new_window.shown.connect (() => {
            if (shown_id != 0) {
                SignalHandler.disconnect (new_window, shown_id);
                shown_id = 0;
            }

            if (unmanaged || !Utils.get_window_is_normal (new_window)) {
                return;
            }

            workspace_hide_tracker.recalculate_all_workspaces ();
        });
    }

    private void hide () {
        user_revealed = false;
        if (anchor == BOTTOM) {
            DesktopIntegration.request_dock_dismiss_popovers ();
        }
        if (!workspace_wants_hide && workspace_gesture_controller.progress == 0.0) {
            user_gesture_controller.jump (1);
        } else {
            user_gesture_controller.goto (1);
        }
    }

    private void show () {
        user_revealed = true;
        if (!workspace_wants_hide && workspace_gesture_controller.progress == 0.0) {
            user_gesture_controller.jump (0);
        } else {
            user_gesture_controller.goto (0);
        }
    }

    private void setup_pantheon_plus_settings () {
        string config_dir = Path.build_filename (Environment.get_user_config_dir (), "pantheon-plus");
        settings_file_path = Path.build_filename (config_dir, "settings.conf");
        reload_pantheon_plus_settings (false);

        try {
            var dir_file = File.new_for_path (config_dir);
            if (!dir_file.query_exists ()) {
                DirUtils.create_with_parents (config_dir, 0755);
            }
            settings_dir_monitor = dir_file.monitor_directory (FileMonitorFlags.WATCH_MOVES, null);
            settings_dir_monitor.changed.connect ((file, other_file, event_type) => {
                if (unmanaged) {
                    return;
                }
                bool matches = (file != null && file.get_basename () == "settings.conf") ||
                               (other_file != null && other_file.get_basename () == "settings.conf");
                if (!matches) {
                    return;
                }
                if (event_type == FileMonitorEvent.CHANGED ||
                    event_type == FileMonitorEvent.CHANGES_DONE_HINT ||
                    event_type == FileMonitorEvent.CREATED ||
                    event_type == FileMonitorEvent.DELETED ||
                    event_type == FileMonitorEvent.MOVED_IN ||
                    event_type == FileMonitorEvent.RENAMED) {
                    reload_pantheon_plus_settings (true);
                }
            });
        } catch (Error e) {
            debug ("PanelWindow: failed to monitor %s: %s", config_dir, e.message);
        }
    }

    private void reload_pantheon_plus_settings (bool recalculate) {
        bool enabled = true;
        try {
            string contents = "";
            if (FileUtils.test (settings_file_path, FileTest.IS_REGULAR) &&
                FileUtils.get_contents (settings_file_path, out contents)) {
                foreach (var raw_line in contents.split ("\n")) {
                    string line = raw_line.strip ();
                    if (line == "" || line.has_prefix ("#") || line.has_prefix (";") || line.has_prefix ("[")) {
                        continue;
                    }
                    int eq = line.index_of_char ('=');
                    if (eq <= 0) {
                        continue;
                    }
                    string k = line.substring (0, eq).strip ();
                    string v = line.substring (eq + 1).strip ().down ();
                    if (k == "wingpanel_overlap_autohide") {
                        enabled = !(v == "false" || v == "0" || v == "no" || v == "off");
                    }
                }
            }
        } catch (Error e) {
            debug ("PanelWindow: failed to read %s: %s", settings_file_path, e.message);
        }

        if (enabled != wingpanel_overlap_autohide) {
            wingpanel_overlap_autohide = enabled;
            if (!wingpanel_overlap_autohide) {
                top_overlap_workspaces.remove_all ();
            }
            if (recalculate && !unmanaged && workspace_hide_tracker != null) {
                workspace_hide_tracker.recalculate_all_workspaces ();
            }
        }
    }

    private void prune_removed_workspaces () {
        if (unmanaged || top_overlap_workspaces.length == 0) {
            return;
        }

        var live = new GLib.GenericSet<unowned Meta.Workspace> (direct_hash, direct_equal);
        foreach (unowned var ws in window.display.get_workspace_manager ().get_workspaces ()) {
            live.add (ws);
        }

        var stale = new GLib.GenericArray<unowned Meta.Workspace> ();
        top_overlap_workspaces.foreach ((ws) => {
            if (!live.contains (ws)) {
                stale.add (ws);
            }
        });
        for (uint i = 0; i < stale.length; i++) {
            top_overlap_workspaces.remove (stale[i]);
        }
    }

    private bool update_overlap (Meta.Workspace workspace) {
        if (starting) {
            return true;
        }

        var overlap = false;
        var focus_overlap = false;
        var focus_maximized_overlap = false;
        var focus_fullscreen_overlap = false;
        var top_window_overlap = false;

        var panel_rect = get_custom_window_rect ();
        var ui_scale = Utils.get_ui_scaling_factor (this.window.display, this.window.get_monitor ());
        var was_top_overlapping = top_overlap_workspaces.contains (workspace);
        var top_threshold = Utils.scale_to_int (
            was_top_overlapping ? TOP_OVERLAP_EXIT_THRESHOLD : TOP_OVERLAP_ENTER_THRESHOLD,
            ui_scale
        );
        var panel_left = panel_rect.x;
        var panel_right = panel_rect.x + panel_rect.width;
        var panel_top = panel_rect.y;
        var panel_bottom = panel_rect.y + panel_rect.height;

        unowned var shell_clients = ShellClientsManager.get_instance ();

        Meta.Window? normal_mru_window, any_mru_window;
        normal_mru_window = InternalUtils.get_mru_window (workspace, out any_mru_window);

        foreach (var window in workspace.list_windows ()) {
            if (window == this.window) {
                continue;
            }

            if (window.minimized || window.is_hidden ()) {
                continue;
            }

            var type = window.get_window_type ();
            if (type == DESKTOP || type == DOCK || type == MENU || type == SPLASHSCREEN) {
                continue;
            }

            var win_rect = window.get_frame_rect ();
            if (win_rect.width <= 0 || win_rect.height <= 0) {
                continue;
            }

            if (wingpanel_overlap_autohide && anchor == TOP && hide_mode == NEVER &&
                !window.maximized_vertically && !window.fullscreen &&
                !window.is_override_redirect () &&
                Utils.get_window_is_normal (window) &&
                (shell_clients == null || !shell_clients.is_shell_window (window))
            ) {
                var horiz_overlap = win_rect.x < panel_right && win_rect.x + win_rect.width > panel_left;
                if (horiz_overlap &&
                    win_rect.y < panel_bottom - top_threshold &&
                    win_rect.y + win_rect.height > panel_top
                ) {
                    top_window_overlap = true;
                }
            }

            if (!panel_rect.overlap (win_rect)) {
                continue;
            }

            overlap = true;

            if (window != normal_mru_window && window != any_mru_window) {
                continue;
            }

            focus_overlap = true;
            focus_maximized_overlap = window.maximized_vertically;
            focus_fullscreen_overlap = window.fullscreen;
        }

        if (wingpanel_overlap_autohide && anchor == TOP && hide_mode == NEVER && top_window_overlap) {
            top_overlap_workspaces.add (workspace);
        } else {
            top_overlap_workspaces.remove (workspace);
        }

        switch (hide_mode) {
            case MAXIMIZED_FOCUS_WINDOW: return focus_maximized_overlap;
            case OVERLAPPING_FOCUS_WINDOW: return focus_overlap;
            case OVERLAPPING_WINDOW: return overlap;
            case ALWAYS: return true;
            case NEVER: return focus_fullscreen_overlap || (wingpanel_overlap_autohide && anchor == TOP && top_window_overlap);
        }

        return false;
    }

    private void make_exclusive () {
        update_strut ();
    }

    private void update_strut () {
        if (hide_mode != NEVER) {
            return;
        }

        var rect = get_custom_window_rect ();

        Meta.Strut strut = {
            rect,
            side_from_anchor (anchor)
        };

        window_struts[window] = strut;

        update_struts ();
    }

    private void update_struts () {
        var list = new SList<Meta.Strut?> ();

        foreach (var window_strut in window_struts.get_values ()) {
            list.append (window_strut);
        }

        foreach (var workspace in wm.get_display ().get_workspace_manager ().get_workspaces ()) {
            workspace.set_builtin_struts (list);
        }
    }

    private void unmake_exclusive () {
        if (window in window_struts) {
            window_struts.remove (window);
            update_struts ();
        }
    }

    private Meta.Side side_from_anchor (Pantheon.Desktop.Anchor anchor) {
        switch (anchor) {
            case BOTTOM:
                return BOTTOM;

            case LEFT:
                return LEFT;

            case RIGHT:
                return RIGHT;

            default:
                return TOP;
        }
    }

    protected override void get_window_position (Mtk.Rectangle window_rect, out int x, out int y) {
        var monitor_rect = window.display.get_monitor_geometry (window.display.get_primary_monitor ());
        switch (anchor) {
            case TOP:
                x = monitor_rect.x + (monitor_rect.width - window_rect.width) / 2;
                y = monitor_rect.y;
                break;

            case BOTTOM:
                x = monitor_rect.x + (monitor_rect.width - window_rect.width) / 2;
                y = monitor_rect.y + monitor_rect.height - window_rect.height;
                break;

            default:
                warning ("Unsupported anchor %s for PanelWindow", anchor.to_string ());
                x = 0;
                y = 0;
                break;
        }
    }

    private void update_target () {
        var to_value = anchor == TOP ? -get_custom_window_rect ().height : get_custom_window_rect ().height;
        hide_target = new PropertyTarget (CUSTOM, actor, "translation-y", typeof (float), 0f, (float) to_value);

        workspace_hide_tracker.recalculate_all_workspaces ();
    }

    private void update_clip () {
        var monitor_geom = window.display.get_monitor_geometry (window.get_monitor ());
        var window_actor = (Meta.WindowActor) window.get_compositor_private ();

        var y = window_actor.y + window_actor.translation_y;

        if (y + window_actor.height > monitor_geom.y + monitor_geom.height) {
            window_actor.set_clip (0, 0, window_actor.width, monitor_geom.y + monitor_geom.height - y);
        } else if (y < monitor_geom.y) {
            window_actor.set_clip (0, monitor_geom.y - y, window_actor.width, window_actor.height);
        } else {
            window_actor.remove_clip ();
        }
    }
}
