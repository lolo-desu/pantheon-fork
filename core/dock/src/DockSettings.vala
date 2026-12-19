/*
 * SPDX-License-Identifier: GPL-3.0
 *
 * Centralized live-reloading settings store for pantheon-plus Dock extensions,
 * reading ~/.config/pantheon-plus/settings.conf (honoring XDG_CONFIG_HOME) with
 * parent-directory WATCH_MOVES monitoring and debounced reload.
 */

public class Dock.DockSettings : Object {
    private const string CONFIG_SUBDIR = "pantheon-plus";
    private const string CONFIG_FILENAME = "settings.conf";
    private const uint RELOAD_DEBOUNCE_MS = 120;

    private static GLib.Once<DockSettings> instance;

    public static unowned DockSettings get_default () {
        return instance.once (() => { return new DockSettings (); });
    }

    public bool dock_tray_wake { get; private set; default = true; }
    public bool dock_tray_dot { get; private set; default = true; }
    public bool dock_hover_zoom { get; private set; default = true; }
    public bool dock_pull_to_window { get; private set; default = true; }
    public bool dock_workspace_active_dot { get; private set; default = true; }
    public bool dock_workspace_middle_click_delete { get; private set; default = true; }
    public bool dock_click_minimize { get; private set; default = true; }

    private FileMonitor? config_dir_monitor = null;
    private string config_file_path = "";
    private uint reload_timeout_id = 0;

    private DockSettings () {}

    construct {
        setup_monitor ();
    }

    ~DockSettings () {
        if (reload_timeout_id != 0) {
            Source.remove (reload_timeout_id);
            reload_timeout_id = 0;
        }
        if (config_dir_monitor != null) {
            config_dir_monitor.cancel ();
            config_dir_monitor = null;
        }
    }

    private void setup_monitor () {
        string config_dir = Path.build_filename (Environment.get_user_config_dir (), CONFIG_SUBDIR);
        config_file_path = Path.build_filename (config_dir, CONFIG_FILENAME);
        DirUtils.create_with_parents (config_dir, 0755);

        reload ();

        try {
            var dir_file = File.new_for_path (config_dir);
            config_dir_monitor = dir_file.monitor_directory (FileMonitorFlags.WATCH_MOVES, null);
            config_dir_monitor.changed.connect ((file, other_file, event_type) => {
                bool matches = (file != null && file.get_basename () == CONFIG_FILENAME) ||
                               (other_file != null && other_file.get_basename () == CONFIG_FILENAME);
                if (!matches) {
                    return;
                }
                if (event_type == FileMonitorEvent.CHANGED ||
                    event_type == FileMonitorEvent.CHANGES_DONE_HINT ||
                    event_type == FileMonitorEvent.CREATED ||
                    event_type == FileMonitorEvent.DELETED ||
                    event_type == FileMonitorEvent.MOVED_IN ||
                    event_type == FileMonitorEvent.RENAMED) {
                    schedule_reload ();
                }
            });
        } catch (Error e) {
            warning ("DockSettings: failed to monitor %s: %s", config_dir, e.message);
        }
    }

    private void schedule_reload () {
        if (reload_timeout_id != 0) {
            Source.remove (reload_timeout_id);
        }
        reload_timeout_id = Timeout.add (RELOAD_DEBOUNCE_MS, () => {
            reload_timeout_id = 0;
            reload ();
            return Source.REMOVE;
        });
    }

    public void reload () {
        bool new_tray_wake = true;
        bool new_tray_dot = true;
        bool new_hover_zoom = true;
        bool new_pull_to_window = true;
        bool new_ws_active_dot = true;
        bool new_ws_right_click_delete = true;
        bool new_ws_middle_click_delete = true;
        bool has_ws_middle_click_delete = false;
        bool new_click_minimize = true;

        try {
            string contents = "";
            if (FileUtils.test (config_file_path, FileTest.IS_REGULAR) &&
                FileUtils.get_contents (config_file_path, out contents)) {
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
                    bool parsed = !(v == "false" || v == "0" || v == "no" || v == "off");
                    switch (k) {
                        case "dock_tray_wake":
                            new_tray_wake = parsed;
                            break;
                        case "dock_tray_dot":
                            new_tray_dot = parsed;
                            break;
                        case "dock_hover_zoom":
                            new_hover_zoom = parsed;
                            break;
                        case "dock_pull_to_window":
                            new_pull_to_window = parsed;
                            break;
                        case "dock_workspace_active_dot":
                            new_ws_active_dot = parsed;
                            break;
                        case "dock_workspace_right_click_delete":
                            new_ws_right_click_delete = parsed;
                            break;
                        case "dock_workspace_middle_click_delete":
                            new_ws_middle_click_delete = parsed;
                            has_ws_middle_click_delete = true;
                            break;
                        case "dock_click_minimize":
                            new_click_minimize = parsed;
                            break;
                    }
                }
            }
        } catch (Error e) {
            debug ("DockSettings: config read failed: %s", e.message);
        }

        if (!has_ws_middle_click_delete) {
            new_ws_middle_click_delete = new_ws_right_click_delete;
        }

        if (new_tray_wake != dock_tray_wake) {
            dock_tray_wake = new_tray_wake;
        }
        if (new_tray_dot != dock_tray_dot) {
            dock_tray_dot = new_tray_dot;
        }
        if (new_hover_zoom != dock_hover_zoom) {
            dock_hover_zoom = new_hover_zoom;
        }
        if (new_pull_to_window != dock_pull_to_window) {
            dock_pull_to_window = new_pull_to_window;
        }
        if (new_ws_active_dot != dock_workspace_active_dot) {
            dock_workspace_active_dot = new_ws_active_dot;
        }
        if (new_ws_middle_click_delete != dock_workspace_middle_click_delete) {
            dock_workspace_middle_click_delete = new_ws_middle_click_delete;
        }
        if (new_click_minimize != dock_click_minimize) {
            dock_click_minimize = new_click_minimize;
        }
    }
}
