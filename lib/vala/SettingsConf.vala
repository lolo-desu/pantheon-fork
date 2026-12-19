/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Shared key=value config reader and atomic-save-safe parent-directory
 * FileMonitor watcher for Pantheon Plus Gala plugins.
 *
 * Declared as namespace-level internal functions (no GObject / GType) so
 * multiple Gala plugins compiled standalone can include this file without
 * any GType or dynamic symbol collision inside the gala process.
 */

namespace PantheonPlus.SettingsConf {

    internal delegate void ChangedCallback ();

    internal string config_path (string relative_path) {
        return Path.build_filename (Environment.get_user_config_dir (), relative_path);
    }

    internal string strip_quotes (string raw) {
        string val = raw.strip ();
        if (val.length >= 2 &&
            ((val.has_prefix ("\"") && val.has_suffix ("\"")) ||
             (val.has_prefix ("'") && val.has_suffix ("'")))) {
            return val.substring (1, val.length - 2).strip ();
        }
        return val;
    }

    /**
     * Read a simple key=value file into a HashTable, skipping blank lines,
     * '#', ';' comments, and '[section]' headers, and stripping matching quotes.
     */
    internal HashTable<string, string> read_file (string path, bool lowercase_keys = true) {
        var map = new HashTable<string, string> (str_hash, str_equal);
        if (!FileUtils.test (path, FileTest.IS_REGULAR)) {
            return map;
        }

        try {
            string contents = "";
            if (!FileUtils.get_contents (path, out contents)) {
                return map;
            }
            foreach (string raw_line in contents.split ("\n")) {
                string line = raw_line.strip ();
                if (line.length == 0 ||
                    line.has_prefix ("#") ||
                    line.has_prefix (";") ||
                    line.has_prefix ("[")) {
                    continue;
                }
                int eq = line.index_of_char ('=');
                if (eq <= 0) {
                    continue;
                }
                string key = line.substring (0, eq).strip ();
                if (lowercase_keys) {
                    key = key.down ();
                }
                string val = strip_quotes (line.substring (eq + 1));
                map.insert (key, val);
            }
        } catch (FileError e) {
            debug ("SettingsConf: failed to read %s: %s", path, e.message);
        }

        return map;
    }

    internal string? get_string (string path, string key, bool lowercase_keys = true) {
        var map = read_file (path, lowercase_keys);
        string lookup_key = lowercase_keys ? key.down () : key;
        return map.lookup (lookup_key);
    }

    internal double get_double (
        string path,
        string key,
        double fallback,
        double min_val,
        double max_val,
        bool lowercase_keys = true
    ) {
        string? raw = get_string (path, key, lowercase_keys);
        if (raw == null || raw.length == 0) {
            return fallback;
        }
        double parsed = 0.0;
        if (double.try_parse (raw, out parsed) && parsed >= min_val && parsed <= max_val) {
            return parsed;
        }
        return fallback;
    }

    internal bool get_bool (
        string path,
        string key,
        bool fallback,
        bool lowercase_keys = true
    ) {
        string? raw = get_string (path, key, lowercase_keys);
        if (raw == null || raw.length == 0) {
            return fallback;
        }
        return parse_bool (raw, fallback);
    }

    internal bool parse_bool (string val, bool fallback) {
        string low = val.strip ().down ();
        if (low == "true" || low == "1" || low == "yes" || low == "on") {
            return true;
        }
        if (low == "false" || low == "0" || low == "no" || low == "off") {
            return false;
        }
        return fallback;
    }

    /**
     * Watch a config file by monitoring its parent directory with WATCH_MOVES,
     * so atomic saves via rename / os.replace() are reliably detected even when
     * the target file did not exist at startup or gets replaced by a new inode.
     *
     * Cancel and unref the returned FileMonitor in stop()/destroy() to clean up
     * both the inotify watch and any pending debounce timer.
     */
    internal FileMonitor? watch_file (
        string path,
        owned ChangedCallback on_changed,
        uint debounce_ms = 150
    ) {
        var target_file = File.new_for_path (path);
        var parent_dir = target_file.get_parent ();
        string? target_name = target_file.get_basename ();
        if (parent_dir == null || target_name == null || target_name.length == 0) {
            return null;
        }

        FileMonitor monitor;
        try {
            monitor = parent_dir.monitor_directory (FileMonitorFlags.WATCH_MOVES, null);
        } catch (Error e) {
            debug ("SettingsConf: directory monitor unavailable for %s: %s", path, e.message);
            return null;
        }

        uint timer_id = 0;
        bool cancelled = false;

        monitor.notify["cancelled"].connect (() => {
            cancelled = true;
            if (timer_id != 0) {
                Source.remove (timer_id);
                timer_id = 0;
            }
        });

        monitor.changed.connect ((f, other, ev) => {
            if (cancelled) {
                return;
            }
            bool relevant_event = (
                ev == FileMonitorEvent.CHANGED ||
                ev == FileMonitorEvent.CHANGES_DONE_HINT ||
                ev == FileMonitorEvent.CREATED ||
                ev == FileMonitorEvent.DELETED ||
                ev == FileMonitorEvent.MOVED_IN ||
                ev == FileMonitorEvent.MOVED_OUT ||
                ev == FileMonitorEvent.RENAMED
            );
            if (!relevant_event) {
                return;
            }

            string? f_name = (f != null) ? f.get_basename () : null;
            string? o_name = (other != null) ? other.get_basename () : null;
            if (f_name != target_name && o_name != target_name) {
                return;
            }

            if (timer_id != 0) {
                Source.remove (timer_id);
                timer_id = 0;
            }

            if (debounce_ms == 0) {
                on_changed ();
            } else {
                timer_id = Timeout.add (debounce_ms, () => {
                    timer_id = 0;
                    if (!cancelled) {
                        on_changed ();
                    }
                    return Source.REMOVE;
                });
            }
        });

        return monitor;
    }
}
