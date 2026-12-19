/*
 * Copyright (C) 2026 Milo / Pantheon Plus
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace PantheonLauncher {

    public class Config : GLib.Object {
        public bool enabled { get; set; default = true; }
        public bool backdrop_dim { get; set; default = false; }
        public int max_results { get; set; default = 8; }

        public string config_path { get; private set; }

        public Config () {
            config_path = Path.build_filename (
                Environment.get_user_config_dir (),
                "pantheon-plus",
                "settings.conf"
            );
            reload ();
        }

        public void reload () {
            enabled = true;
            backdrop_dim = false;
            max_results = 8;

            if (!FileUtils.test (config_path, FileTest.IS_REGULAR)) {
                return;
            }

            string contents;
            try {
                FileUtils.get_contents (config_path, out contents);
            } catch (FileError e) {
                warning ("Failed to read config %s: %s", config_path, e.message);
                return;
            }

            string current_section = "";
            foreach (unowned string raw_line in contents.split ("\n")) {
                string line = raw_line.strip ();
                if (line.length == 0 || line.has_prefix ("#") || line.has_prefix (";")) {
                    continue;
                }

                if (line.has_prefix ("[") && line.has_suffix ("]")) {
                    current_section = line.substring (1, line.length - 2).strip ().down ();
                    continue;
                }

                int eq_idx = line.index_of_char ('=');
                if (eq_idx <= 0) {
                    continue;
                }

                string key = line.substring (0, eq_idx).strip ().down ();
                string val = line.substring (eq_idx + 1).strip ();

                // Strip optional inline comments if unquoted
                int hash_idx = val.index_of (" #");
                if (hash_idx >= 0) {
                    val = val.substring (0, hash_idx).strip ();
                }

                bool in_launcher_section = (current_section == "launcher");

                if (key == "launcher_enabled" || (in_launcher_section && key == "enabled")) {
                    enabled = parse_bool (val, true);
                } else if (key == "launcher_backdrop_dim" || (in_launcher_section && key == "backdrop_dim")) {
                    backdrop_dim = parse_bool (val, false);
                } else if (key == "launcher_max_results" || (in_launcher_section && key == "max_results")) {
                    int parsed = int.parse (val);
                    if (parsed >= 1 && parsed <= 20) {
                        max_results = parsed;
                    }
                }
            }
        }

        private static bool parse_bool (string raw, bool fallback) {
            string lower = raw.down ();
            if (lower == "true" || lower == "1" || lower == "yes" || lower == "on") {
                return true;
            }
            if (lower == "false" || lower == "0" || lower == "no" || lower == "off") {
                return false;
            }
            return fallback;
        }
    }
}
