/*
 * SPDX-License-Identifier: GPL-2-or-later
 * SPDX-FileCopyrightText: 2011-2015 Wingpanel Developers (http://launchpad.net/wingpanel)
 *                         2025 elementary, Inc. (https://elementary.io)
 */

public enum BackgroundState {
    LIGHT,
    DARK,
    MAXIMIZED,
    TRANSLUCENT_DARK,
    TRANSLUCENT_LIGHT
}

public class WingpanelInterface.BackgroundManager : Object {
    private const int MINIMIZE_DURATION = 200;
    private const int SNAP_DURATION = 250;
    private const int TOUCH_DURATION = 150;
    private const int WALLPAPER_TRANSITION_DURATION = 150;
    private const int WORKSPACE_SWITCH_DURATION = 300;
    private const double ACUTANCE_THRESHOLD = 8;
    private const double STD_THRESHOLD = 45;
    private const double LUMINANCE_THRESHOLD = 180;
    // Logical px below Wingpanel's bottom edge that triggers solid black background (State B):
    // - Enter State B when a qualifying window's top edge is <= panel_bottom + 6px
    // - Exit State B back to State A when > panel_bottom + 8px (2px hysteresis prevents drag flicker)
    private const int TOUCH_ENTER_TOLERANCE = 6;
    private const int TOUCH_EXIT_TOLERANCE = 8;

    public signal void state_changed (BackgroundState state, uint animation_duration);

    public int panel_height { private get; construct; }

    private ulong wallpaper_hook_id;
    private bool showing_desktop = false;
    private unowned Meta.Workspace? current_workspace = null;
    private BackgroundState current_state = BackgroundState.LIGHT;
    private Utils.ColorInformation? bk_color_info = null;
    private GLib.GenericSet<unowned Meta.Window> tracked_windows = new GLib.GenericSet<unowned Meta.Window> (direct_hash, direct_equal);
    private uint geometry_check_idle_id = 0;
    private bool has_touching_window = false;
    private bool wingpanel_touch_black = true;
    private FileMonitor? settings_dir_monitor = null;
    private string settings_file_path = "";

    public BackgroundManager (int panel_height) {
        Object (panel_height: panel_height);

        setup_pantheon_plus_settings ();
        connect_signals ();
        update_bk_color_info.begin ((obj, res) => {
            update_bk_color_info.end (res);
            update_current_workspace ();
        });
    }

    ~BackgroundManager () {
        cleanup ();
    }

    public void cleanup () {
        if (geometry_check_idle_id != 0) {
            Source.remove (geometry_check_idle_id);
            geometry_check_idle_id = 0;
        }

        if (settings_dir_monitor != null) {
            settings_dir_monitor.cancel ();
            settings_dir_monitor = null;
        }

        if (wallpaper_hook_id != 0) {
            var signal_id = GLib.Signal.lookup ("changed", Main.wm.background_group.get_type ());
            GLib.Signal.remove_emission_hook (signal_id, wallpaper_hook_id);
            wallpaper_hook_id = 0;
        }

        if (current_workspace != null) {
            SignalHandler.disconnect_matched (current_workspace, SignalMatchType.DATA, 0, 0, null, null, this);
            current_workspace = null;
        }

        if (Main.display != null) {
            SignalHandler.disconnect_matched (Main.display, SignalMatchType.DATA, 0, 0, null, null, this);
            unowned var manager = Main.display.get_workspace_manager ();
            if (manager != null) {
                SignalHandler.disconnect_matched (manager, SignalMatchType.DATA, 0, 0, null, null, this);
            }
            unowned var context = Main.display.get_context ();
            if (context != null) {
                unowned var monitor_manager = context.get_backend ().get_monitor_manager ();
                if (monitor_manager != null) {
                    SignalHandler.disconnect_matched (monitor_manager, SignalMatchType.DATA, 0, 0, null, null, this);
                }
            }
        }

        tracked_windows.foreach ((window) => {
            SignalHandler.disconnect_matched (window, SignalMatchType.DATA, 0, 0, null, null, this);
        });
        tracked_windows.remove_all ();
    }

    private void connect_signals () {
        unowned Meta.WorkspaceManager manager = Main.display.get_workspace_manager ();
        manager.workspace_switched.connect (() => update_current_workspace ());
        manager.showing_desktop_changed.connect (() => {
            showing_desktop  = !showing_desktop;
            check_for_state_change (WALLPAPER_TRANSITION_DURATION);
        });

        Main.display.window_created.connect (register_window);
        foreach (unowned Meta.Window window in Main.display.list_all_windows ()) {
            register_window (window);
        }

        unowned var monitor_manager = Main.display.get_context ().get_backend ().get_monitor_manager ();
        monitor_manager.monitors_changed.connect (schedule_geometry_check);

        var signal_id = GLib.Signal.lookup ("changed", Main.wm.background_group.get_type ());

        wallpaper_hook_id = GLib.Signal.add_emission_hook (signal_id, 0, (ihint, param_values) => {
            update_bk_color_info.begin ((obj, res) => {
                update_bk_color_info.end (res);
                check_for_state_change (WALLPAPER_TRANSITION_DURATION);
            });

            return true;
#if VALA_0_42
        });
#else
        }, null);
#endif
    }

    private void update_current_workspace () {
        unowned Meta.WorkspaceManager manager = Main.display.get_workspace_manager ();
        unowned var workspace = manager.get_active_workspace ();

        if (workspace == null) {
            warning ("Cannot get active workspace");

            return;
        }

        if (current_workspace != null) {
            current_workspace.window_added.disconnect (on_window_added);
            current_workspace.window_removed.disconnect (on_window_removed);
        }

        if (current_workspace != workspace) {
            has_touching_window = false;
        }
        current_workspace = workspace;

        foreach (unowned Meta.Window window in current_workspace.list_windows ()) {
            register_window (window);
        }

        current_workspace.window_added.connect (on_window_added);
        current_workspace.window_removed.connect (on_window_removed);

        check_for_state_change (WORKSPACE_SWITCH_DURATION);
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
            debug ("BackgroundManager: failed to monitor %s: %s", config_dir, e.message);
        }
    }

    private void reload_pantheon_plus_settings (bool recheck) {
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
                    if (k == "wingpanel_touch_black") {
                        enabled = !(v == "false" || v == "0" || v == "no" || v == "off");
                    }
                }
            }
        } catch (Error e) {
            debug ("BackgroundManager: failed to read %s: %s", settings_file_path, e.message);
        }

        if (enabled != wingpanel_touch_black) {
            wingpanel_touch_black = enabled;
            has_touching_window = false;
            if (recheck) {
                check_for_state_change (TOUCH_DURATION);
            }
        }
    }

    private static bool is_trackable_window (Meta.Window window) {
        if (window.is_override_redirect ()) {
            return false;
        }

        if (!Gala.Utils.get_window_is_normal (window)) {
            return false;
        }

        unowned string? app_id = window.get_gtk_application_id ();
        if (app_id == "io.elementary.wingpanel" || app_id == "io.elementary.dock") {
            return false;
        }

        return true;
    }

    private void unregister_window (Meta.Window window) {
        if (tracked_windows.remove (window)) {
            SignalHandler.disconnect_matched (window, SignalMatchType.DATA, 0, 0, null, null, this);
        }
    }

    private void register_window (Meta.Window window) {
        if (!is_trackable_window (window)) {
            return;
        }

        if (tracked_windows.contains (window)) {
            return;
        }

        tracked_windows.add (window);

        window.notify["window-type"].connect ((obj, pspec) => {
            var w = (Meta.Window) obj;
            if (!is_trackable_window (w)) {
                unregister_window (w);
                schedule_geometry_check ();
            }
        });

        window.notify["maximized-vertically"].connect (() => {
            check_for_state_change (SNAP_DURATION);
        });

        window.notify["minimized"].connect (() => {
            check_for_state_change (MINIMIZE_DURATION);
        });

        window.notify["fullscreen"].connect (() => {
            check_for_state_change (SNAP_DURATION);
        });

        window.shown.connect (() => {
            check_for_state_change (SNAP_DURATION);
        });

        window.workspace_changed.connect (() => {
            check_for_state_change (WORKSPACE_SWITCH_DURATION);
        });

        window.notify["on-all-workspaces"].connect (() => {
            check_for_state_change (WORKSPACE_SWITCH_DURATION);
        });

        window.position_changed.connect (schedule_geometry_check);
        window.size_changed.connect (schedule_geometry_check);

        window.unmanaged.connect ((w) => {
            tracked_windows.remove (w);
            schedule_geometry_check ();
        });
    }

    private void schedule_geometry_check () {
        if (geometry_check_idle_id != 0) {
            return;
        }

        geometry_check_idle_id = Idle.add_full (Priority.HIGH_IDLE, () => {
            geometry_check_idle_id = 0;
            check_for_state_change (TOUCH_DURATION);
            return Source.REMOVE;
        });
    }

    private void on_window_added (Meta.Window window) {
        register_window (window);

        check_for_state_change (SNAP_DURATION);
    }

    private void on_window_removed (Meta.Window window) {
        check_for_state_change (SNAP_DURATION, window);
    }

    public async void update_bk_color_info () {
        SourceFunc callback = update_bk_color_info.callback;

        Utils.get_background_color_information.begin (Main.wm, panel_height, (obj, res) => {
            try {
                bk_color_info = Utils.get_background_color_information.end (res);
            } catch (Error e) {
                warning (e.message);
            } finally {
                callback ();
            }
        });

        yield;
    }

    /**
     * Check if Wingpanel's background state should change.
     *
     * The state is defined as follows:
     *  - If there's a maximized or fullscreen window, the state should be MAXIMIZED;
     *  - If no information about the background could be gathered, it should be TRANSLUCENT;
     *  - If there's too much contrast or sharpness, it should be TRANSLUCENT;
     *  - If the background is too bright, it should be DARK;
     *  - Else it should be LIGHT.
     */
    private void check_for_state_change (uint animation_duration, Meta.Window? exclude = null) {
        if (current_workspace == null) {
            return;
        }

        if (showing_desktop) {
            has_touching_window = false;
            if (current_state != LIGHT) {
                state_changed (current_state = LIGHT, animation_duration);
            }
            return;
        }

        var primary = Main.display.get_primary_monitor ();
        var mon_geom = Main.display.get_monitor_geometry (primary);
        var work_area = current_workspace.get_work_area_for_monitor (primary);
        var ui_scale = Gala.Utils.get_ui_scaling_factor (Main.display, primary);

        int top_strut = work_area.y - mon_geom.y;
        int effective_panel_height = top_strut > 0
            ? top_strut
            : Gala.Utils.scale_to_int (panel_height > 0 ? panel_height : 32, ui_scale);

        int panel_left = mon_geom.x;
        int panel_right = mon_geom.x + mon_geom.width;
        int panel_top = mon_geom.y;
        int panel_bottom = mon_geom.y + effective_panel_height;

        int touch_tolerance = Gala.Utils.scale_to_int (
            has_touching_window ? TOUCH_EXIT_TOLERANCE : TOUCH_ENTER_TOLERANCE,
            ui_scale
        );

        bool has_fullscreen_window = false;
        bool has_maximized_window = false;
        bool touching_or_overlapping = false;

        foreach (unowned var window in current_workspace.list_windows ()) {
            if (window == exclude) {
                continue;
            }

            var rect = window.get_frame_rect ();
            if (window.minimized || window.is_hidden () ||
                rect.width <= 0 || rect.height <= 0 || !is_trackable_window (window)) {
                continue;
            }

            if (window.fullscreen) {
                if (window.is_on_primary_monitor ()) {
                    has_fullscreen_window = true;
                }
                continue;
            }

            if (window.maximized_vertically) {
                if (window.is_on_primary_monitor ()) {
                    has_maximized_window = true;
                }
                continue;
            }

            if (wingpanel_touch_black) {
                bool horiz_intersects = rect.x < panel_right && rect.x + rect.width > panel_left;
                if (horiz_intersects &&
                    rect.y <= panel_bottom + touch_tolerance &&
                    rect.y + rect.height > panel_top
                ) {
                    touching_or_overlapping = true;
                }
            }
        }

        has_touching_window = wingpanel_touch_black && touching_or_overlapping;

        BackgroundState new_state;

        if (has_maximized_window || (wingpanel_touch_black && touching_or_overlapping)) {
            new_state = BackgroundState.MAXIMIZED;
        } else if (has_fullscreen_window) {
            new_state = BackgroundState.TRANSLUCENT_LIGHT;
        } else if (bk_color_info == null) {
            new_state = BackgroundState.TRANSLUCENT_LIGHT;
        } else {
            var luminance_std = Math.sqrt (bk_color_info.luminance_variance);

            bool bg_is_busy = luminance_std > STD_THRESHOLD ||
                (bk_color_info.mean_luminance < LUMINANCE_THRESHOLD &&
                bk_color_info.mean_luminance + 1.645 * luminance_std > LUMINANCE_THRESHOLD ) ||
                bk_color_info.mean_acutance > ACUTANCE_THRESHOLD;

            bool bg_is_dark = bk_color_info.mean_luminance > LUMINANCE_THRESHOLD;
            bool bg_is_busy_dark = bk_color_info.mean_luminance * 1.25 > LUMINANCE_THRESHOLD;

            if (bg_is_busy && bg_is_busy_dark) {
                new_state = BackgroundState.TRANSLUCENT_DARK;
            } else if (bg_is_busy) {
                new_state = BackgroundState.TRANSLUCENT_LIGHT;
            } else if (bg_is_dark) {
                new_state = BackgroundState.DARK;
            } else {
                new_state = BackgroundState.LIGHT;
            }
        }

        if (new_state != current_state) {
            state_changed (current_state = new_state, animation_duration);
        }
    }
}
