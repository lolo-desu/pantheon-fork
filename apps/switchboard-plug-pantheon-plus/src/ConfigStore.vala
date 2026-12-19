/*
 * ConfigStore.vala — Safe atomic config, GSettings, GTK CSS/INI & service helpers
 * for Pantheon Plus Switchboard System Settings plug.
 */

namespace PantheonPlusPlug {

    public class ConfigStore : GLib.Object {
        public string config_home { get; private set; }
        public string data_home { get; private set; }
        public string settings_conf_path { get; private set; }
        public string rounded_conf_path { get; private set; }
        public string gtk3_ini_path { get; private set; }
        public string gtk4_ini_path { get; private set; }
        public string gtk3_css_path { get; private set; }
        public string gtk4_css_path { get; private set; }
        public string quickphrase_conf_path { get; private set; }

        public ConfigStore () {
            config_home = Environment.get_user_config_dir ();
            data_home = Environment.get_user_data_dir ();
            settings_conf_path = Path.build_filename (config_home, "pantheon-plus", "settings.conf");
            rounded_conf_path = Path.build_filename (config_home, "gala-rounded-corners.conf");
            gtk3_ini_path = Path.build_filename (config_home, "gtk-3.0", "settings.ini");
            gtk4_ini_path = Path.build_filename (config_home, "gtk-4.0", "settings.ini");
            gtk3_css_path = Path.build_filename (config_home, "gtk-3.0", "gtk.css");
            gtk4_css_path = Path.build_filename (config_home, "gtk-4.0", "gtk.css");
            quickphrase_conf_path = Path.build_filename (config_home, "fcitx5", "conf", "quickphrase.conf");
        }

        // ---- Atomic file I/O & KV files ----

        public static bool atomic_write (string path, string content) {
            try {
                string? dir = Path.get_dirname (path);
                if (dir != null && dir.length > 0) {
                    DirUtils.create_with_parents (dir, 0755);
                }
                string tmp = "%s.tmp.%d".printf (path, (int) Posix.getpid ());
                FileUtils.set_contents (tmp, content);
                if (FileUtils.rename (tmp, path) != 0) {
                    FileUtils.unlink (tmp);
                    return false;
                }
                return true;
            } catch (Error e) {
                warning ("PantheonPlusPlug: atomic_write failed for %s: %s", path, e.message);
                return false;
            }
        }

        public static Gee.HashMap<string, string> read_kv (string path, bool lower_keys = false) {
            var map = new Gee.HashMap<string, string> ();
            string content;
            try {
                if (!FileUtils.get_contents (path, out content)) {
                    return map;
                }
            } catch (Error e) {
                return map;
            }
            foreach (unowned string raw in content.split ("\n")) {
                string line = raw.strip ();
                if (line.length == 0 || line.has_prefix ("#") || line.has_prefix (";") || line.has_prefix ("[")) {
                    continue;
                }
                int eq = line.index_of_char ('=');
                if (eq <= 0) {
                    continue;
                }
                string k = line.substring (0, eq).strip ();
                string v = line.substring (eq + 1).strip ();
                if (k.length > 0) {
                    map.set (lower_keys ? k.down () : k, v);
                }
            }
            return map;
        }

        public static void update_kv (
            string path,
            Gee.Map<string, string> updates,
            string header_comment = "# Pantheon Plus configuration",
            bool case_insensitive = false
        ) {
            string existing = "";
            bool existed = false;
            try {
                existed = FileUtils.get_contents (path, out existing);
            } catch (Error e) {
                existed = false;
            }

            var pending = new Gee.HashMap<string, string> ();
            var canon = new Gee.HashMap<string, string> ();
            foreach (var entry in updates.entries) {
                string lookup = case_insensitive ? entry.key.down () : entry.key;
                pending.set (lookup, entry.value);
                canon.set (lookup, entry.key);
            }

            var written = new Gee.HashSet<string> ();
            var out_lines = new GLib.GenericArray<string> ();

            if (existed) {
                string[] lines = existing.split ("\n");
                int n = lines.length;
                if (n > 0 && lines[n - 1] == "") {
                    n--;
                }
                for (int i = 0; i < n; i++) {
                    string raw = lines[i];
                    string line = raw.strip ();
                    if (line.length > 0 && !line.has_prefix ("#") && !line.has_prefix (";") && !line.has_prefix ("[")) {
                        int eq = line.index_of_char ('=');
                        if (eq > 0) {
                            string k = line.substring (0, eq).strip ();
                            string lookup = case_insensitive ? k.down () : k;
                            if (pending.has_key (lookup)) {
                                out_lines.add ("%s=%s".printf (canon.get (lookup), pending.get (lookup)));
                                written.add (lookup);
                                continue;
                            }
                        }
                    }
                    out_lines.add (raw);
                }
            } else if (header_comment.length > 0) {
                out_lines.add (header_comment);
            }

            foreach (var entry in updates.entries) {
                string lookup = case_insensitive ? entry.key.down () : entry.key;
                if (!written.contains (lookup)) {
                    out_lines.add ("%s=%s".printf (entry.key, entry.value));
                }
            }

            var sb = new StringBuilder ();
            for (int i = 0; i < out_lines.length; i++) {
                sb.append (out_lines[i]);
                sb.append_c ('\n');
            }
            atomic_write (path, sb.str);
        }

        public static bool parse_bool (string? val, bool def_val) {
            if (val == null) return def_val;
            string low = val.strip ().down ();
            if (low == "true" || low == "1" || low == "yes" || low == "on") return true;
            if (low == "false" || low == "0" || low == "no" || low == "off") return false;
            return def_val;
        }

        public static double parse_double (string? val, double def_val, double lo, double hi) {
            if (val == null || val.strip ().length == 0) return def_val;
            double v = double.parse (val.strip ());
            if (v < lo) v = lo;
            if (v > hi) v = hi;
            return v;
        }

        // ---- Safe GSettings helpers ----

        public static GLib.Settings? get_gsettings (string schema_id) {
            var src = SettingsSchemaSource.get_default ();
            if (src == null) return null;
            var schema = src.lookup (schema_id, true);
            if (schema == null) return null;
            return new GLib.Settings (schema_id);
        }

        public static bool gsettings_has_key (string schema_id, string key) {
            var src = SettingsSchemaSource.get_default ();
            if (src == null) return false;
            var schema = src.lookup (schema_id, true);
            return schema != null && schema.has_key (key);
        }

        // ---- GTK3 / GTK4 settings.ini key sync ----

        public void sync_gtk_ini_key (string key, string val) {
            string[] paths = { gtk3_ini_path, gtk4_ini_path };
            foreach (unowned string p in paths) {
                string content = "";
                bool existed = false;
                try {
                    existed = FileUtils.get_contents (p, out content);
                } catch (Error e) {
                    existed = false;
                }
                var out_lines = new GLib.GenericArray<string> ();
                bool replaced = false;
                bool has_settings_section = false;

                if (existed) {
                    string[] lines = content.split ("\n");
                    int n = lines.length;
                    if (n > 0 && lines[n - 1] == "") n--;
                    for (int i = 0; i < n; i++) {
                        string line = lines[i];
                        string stripped = line.strip ();
                        if (stripped == "[Settings]") {
                            has_settings_section = true;
                        }
                        if (stripped.has_prefix (key + "=") || stripped.has_prefix (key + " =")) {
                            out_lines.add ("%s=%s".printf (key, val));
                            replaced = true;
                        } else {
                            out_lines.add (line);
                        }
                    }
                }
                if (!has_settings_section) {
                    if (out_lines.length == 0) {
                        out_lines.add ("[Settings]");
                    }
                }
                if (!replaced) {
                    out_lines.add ("%s=%s".printf (key, val));
                }
                var sb = new StringBuilder ();
                for (int i = 0; i < out_lines.length; i++) {
                    sb.append (out_lines[i]);
                    sb.append_c ('\n');
                }
                atomic_write (p, sb.str);
            }
        }

        public void set_window_button_layout (string layout) {
            var s_wm = get_gsettings ("org.gnome.desktop.wm.preferences");
            if (s_wm != null && gsettings_has_key ("org.gnome.desktop.wm.preferences", "button-layout")) {
                s_wm.set_string ("button-layout", layout);
            }
            sync_gtk_ini_key ("gtk-decoration-layout", layout);
        }

        public string get_window_button_layout () {
            var s_wm = get_gsettings ("org.gnome.desktop.wm.preferences");
            if (s_wm != null && gsettings_has_key ("org.gnome.desktop.wm.preferences", "button-layout")) {
                return s_wm.get_string ("button-layout").strip ();
            }
            return "close:maximize";
        }

        // ---- Managed GTK CSS blocks ----

        private static string replace_or_append_block (string text, string tag, string body) {
            string start_m = "/* pantheon-plus:start %s */".printf (tag);
            string end_m = "/* pantheon-plus:end %s */".printf (tag);
            string block = "%s\n%s\n%s".printf (start_m, body, end_m);
            int s_idx = text.index_of (start_m);
            int e_idx = text.index_of (end_m);
            if (s_idx >= 0 && e_idx > s_idx) {
                return text.substring (0, s_idx) + block + text.substring (e_idx + end_m.length);
            }
            if (text.length == 0) {
                return block + "\n";
            }
            string sep = text.has_suffix ("\n\n") ? "" : (text.has_suffix ("\n") ? "\n" : "\n\n");
            return text + sep + block + "\n";
        }

        public void sync_gtk_css_radius (double radius) {
            string px = "%dpx".printf ((int) Math.round (radius));

            string gtk4_body =
                ":root {\n" +
                "    --window-radius: %s;\n".printf (px) +
                "}\n\n" +
                "window.csd:not(.maximized):not(.fullscreen):not(.tiled):not(.tiled-top):not(.tiled-bottom)" +
                ":not(.tiled-left):not(.tiled-right):not(.popup):not(.tooltip):not(panel) {\n" +
                "    border-radius: %s;\n".printf (px) +
                "}\n\n" +
                "window.csd:not(.maximized):not(.fullscreen):not(.tiled):not(.tiled-top):not(.tiled-bottom)" +
                ":not(.tiled-left):not(.tiled-right):not(.popup):not(.tooltip):not(panel) > headerbar,\n" +
                "window.csd:not(.maximized):not(.fullscreen):not(.tiled):not(.tiled-top):not(.tiled-bottom)" +
                ":not(.tiled-left):not(.tiled-right):not(.popup):not(.tooltip):not(panel) > .titlebar {\n" +
                "    border-radius: %s %s 0 0;\n".printf (px, px) +
                "}\n\n" +
                "panel,\npanel > box {\n    border-radius: 0;\n}";

            string t4 = "";
            try { FileUtils.get_contents (gtk4_css_path, out t4); } catch (Error e) {}
            atomic_write (gtk4_css_path, replace_or_append_block (t4, "radius", gtk4_body));

            string gtk3_body =
                "window.csd:not(.maximized):not(.fullscreen):not(.tiled):not(.tiled-top):not(.tiled-bottom)" +
                ":not(.tiled-left):not(.tiled-right):not(.popup):not(.tooltip) decoration {\n" +
                "    border-radius: %s;\n".printf (px) +
                "}\n\n" +
                "window.csd:not(.maximized):not(.fullscreen):not(.tiled):not(.tiled-top):not(.tiled-bottom)" +
                ":not(.tiled-left):not(.tiled-right):not(.popup):not(.tooltip) .titlebar,\n" +
                "window.csd:not(.maximized):not(.fullscreen):not(.tiled):not(.tiled-top):not(.tiled-bottom)" +
                ":not(.tiled-left):not(.tiled-right):not(.popup):not(.tooltip) headerbar,\n" +
                ".ssd headerbar {\n" +
                "    border-top-left-radius: %s;\n".printf (px) +
                "    border-top-right-radius: %s;\n".printf (px) +
                "}";

            string t3 = "";
            try { FileUtils.get_contents (gtk3_css_path, out t3); } catch (Error e) {}
            atomic_write (gtk3_css_path, replace_or_append_block (t3, "radius", gtk3_body));
        }

        public bool read_hide_app_icon () {
            var kv = read_kv (settings_conf_path);
            if (kv.has_key ("panel_hide_app_icon")) {
                return parse_bool (kv.get ("panel_hide_app_icon"), false);
            }
            string t4 = "";
            try {
                if (!FileUtils.get_contents (gtk4_css_path, out t4)) return false;
            } catch (Error e) {
                return false;
            }
            string start_m = "/* pantheon-plus:start hide-app-icon */";
            string end_m = "/* pantheon-plus:end hide-app-icon */";
            int s = t4.index_of (start_m);
            int e = t4.index_of (end_m);
            if (s >= 0 && e > s) {
                string blk = t4.substring (s + start_m.length, e - (s + start_m.length));
                return blk.contains ("#app-launcher");
            }
            return t4.contains ("#app-launcher\\/entry");
        }

        public void set_hide_app_icon (bool enabled) {
            var updates = new Gee.HashMap<string, string> ();
            updates.set ("panel_hide_app_icon", enabled ? "true" : "false");
            update_kv (settings_conf_path, updates, "# Pantheon Plus Dock & Panel settings");

            string t4 = "";
            try { FileUtils.get_contents (gtk4_css_path, out t4); } catch (Error e) {}
            string body = enabled
                ? "#app-launcher\\/entry > revealer.composited-indicator {\n    padding-left: 10px;\n}\n\n" +
                  "#app-launcher\\/entry > revealer.composited-indicator > grid > image {\n" +
                  "    -gtk-icon-size: 1px;\n    min-width: 0;\n    min-height: 0;\n" +
                  "    margin: 0;\n    margin-left: -1px;\n    padding: 0;\n    opacity: 0;\n}\n\n" +
                  "#app-launcher\\/entry > revealer.composited-indicator > grid > image + label {\n    padding-left: 0;\n}"
                : "/* 隐藏「应用程序」放大镜图标已关闭（由 Pantheon Plus 管理） */";
            atomic_write (gtk4_css_path, replace_or_append_block (t4, "hide-app-icon", body));
        }

        // ---- Fcitx5 quickphrase ----

        public bool read_quickphrase_disabled () {
            string content = "";
            try {
                if (!FileUtils.get_contents (quickphrase_conf_path, out content)) return false;
            } catch (Error e) {
                return false;
            }
            return content.contains ("TriggerKey=") && !content.contains ("TriggerKey=Super+grave");
        }

        public void set_quickphrase_disabled (bool disabled) {
            string body = disabled
                ? "TriggerKey=\nChoose Modifier=None\nSpell=True\nFallbackSpellLanguage=en\n"
                : "TriggerKey=Super+grave\nChoose Modifier=None\nSpell=True\nFallbackSpellLanguage=en\n";
            atomic_write (quickphrase_conf_path, body);
            run_detached ({ "fcitx5-remote", "-r" });
        }

        // ---- AccountsService & Clock ----

        public static void set_clock_format (string fmt) {
            string[] schemas = { "org.gnome.desktop.interface", "io.elementary.desktop.wingpanel.datetime" };
            foreach (unowned string sid in schemas) {
                var s = get_gsettings (sid);
                if (s != null && gsettings_has_key (sid, "clock-format")) {
                    s.set_string ("clock-format", fmt);
                }
            }
            try {
                var bus = Bus.get_sync (BusType.SYSTEM);
                string path = "/org/freedesktop/Accounts/User%u".printf ((uint) Posix.getuid ());
                bus.call_sync (
                    "org.freedesktop.Accounts",
                    path,
                    "org.freedesktop.DBus.Properties",
                    "Set",
                    new Variant ("(ssv)", "io.elementary.pantheon.AccountsService", "TimeFormat", new Variant.string (fmt)),
                    null,
                    DBusCallFlags.NONE,
                    1200
                );
            } catch (Error e) {}
        }

        // ---- Process & Systemd helpers ----

        public static void run_detached (string[] argv) {
            try {
                Process.spawn_async (
                    null, argv, null,
                    SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                    null, null
                );
            } catch (Error e) {}
        }

        public static string run_sync_stdout (string[] argv) {
            try {
                string stdout_buf = "";
                string stderr_buf = "";
                int status = 0;
                Process.spawn_sync (null, argv, null, SpawnFlags.SEARCH_PATH, null, out stdout_buf, out stderr_buf, out status);
                return stdout_buf.strip ();
            } catch (Error e) {
                return "";
            }
        }

        public static bool is_user_service_active (string unit) {
            return run_sync_stdout ({ "systemctl", "--user", "is-active", unit }) == "active";
        }

        public static void set_user_service_enabled (string unit, bool enable) {
            run_detached ({ "systemctl", "--user", enable ? "enable" : "disable", "--now", unit });
        }

        public static void restart_wingpanel () {
            run_detached ({ "pkill", "-TERM", "-f", "(^|/)io\\.elementary\\.wingpanel($| )" });
        }

        public static void restart_dock () {
            run_detached ({ "pkill", "-TERM", "-f", "(^|/)io\\.elementary\\.dock($| )" });
        }

        public static Gee.ArrayList<int> find_pids_by_comm (string exact_basename) {
            var pids = new Gee.ArrayList<int> ();
            try {
                var dir = Dir.open ("/proc");
                string? name;
                while ((name = dir.read_name ()) != null) {
                    if (name.length == 0 || !name[0].isdigit ()) continue;
                    int pid = int.parse (name);
                    if (pid <= 0) continue;
                    uint8[] raw;
                    if (!FileUtils.get_data ("/proc/%d/cmdline".printf (pid), out raw)) continue;
                    if (raw.length == 0) continue;
                    var sb = new StringBuilder ();
                    for (int i = 0; i < raw.length && raw[i] != 0; i++) {
                        sb.append_c ((char) raw[i]);
                    }
                    if (Path.get_basename (sb.str) == exact_basename) {
                        pids.add (pid);
                    }
                }
            } catch (Error e) {}
            return pids;
        }

        public static Gee.HashSet<string> get_loaded_libs (Gee.List<int> pids) {
            var libs = new Gee.HashSet<string> ();
            foreach (int pid in pids) {
                string content;
                try {
                    if (!FileUtils.get_contents ("/proc/%d/maps".printf (pid), out content)) continue;
                } catch (Error e) {
                    continue;
                }
                foreach (unowned string line in content.split ("\n")) {
                    if (!line.contains (".so")) continue;
                    int slash = line.index_of_char ('/');
                    if (slash < 0) continue;
                    string path = line.substring (slash).strip ();
                    if (path.has_suffix (" (deleted)")) {
                        path = path.substring (0, path.length - 10).strip ();
                    }
                    libs.add (Path.get_basename (path));
                }
            }
            return libs;
        }

        public static string discover_wingpanel_dir () {
            string[] pkgs = { "wingpanel", "wingpanel-9" };
            foreach (unowned string pkg in pkgs) {
                string out_dir = run_sync_stdout ({ "pkg-config", "--variable=indicatorsdir", pkg });
                if (out_dir.length > 0 && FileUtils.test (out_dir, FileTest.IS_DIR)) {
                    return out_dir;
                }
            }
            string[] cands = {
                "/usr/lib/x86_64-linux-gnu/wingpanel",
                "/usr/lib/wingpanel-9",
                "/usr/lib/wingpanel"
            };
            foreach (unowned string c in cands) {
                if (FileUtils.test (c, FileTest.IS_DIR)) return c;
            }
            return "/usr/lib/x86_64-linux-gnu/wingpanel";
        }

        public static string find_gala_plugin (string so_name) {
            string[] dirs = {
                "/usr/local/lib/gala/plugins",
                "/usr/local/lib/x86_64-linux-gnu/gala/plugins",
                "/usr/lib/x86_64-linux-gnu/gala/plugins",
                "/usr/lib/gala/plugins"
            };
            foreach (unowned string d in dirs) {
                string p = Path.build_filename (d, so_name);
                if (FileUtils.test (p, FileTest.IS_REGULAR)) return p;
            }
            return Path.build_filename (dirs[0], so_name);
        }

        // ---- Font & Launcher shortcut helpers ----

        private static bool font_family_installed (string family) {
            string out_s = run_sync_stdout ({ "fc-list", ":family=" + family, "family" });
            return out_s.length > 0;
        }

        public static string pick_default_ui_font () {
            string[] cands = { "IBM Plex Sans", "IBM Plex Sans SC", "Inter" };
            foreach (unowned string fam in cands) {
                if (font_family_installed (fam)) {
                    return "%s 10".printf (fam);
                }
            }
            return "Sans 10";
        }

        public static string pick_default_mono_font () {
            string[] cands = { "Maple Mono NF CN", "JetBrainsMono Nerd Font", "IBM Plex Mono" };
            foreach (unowned string fam in cands) {
                if (font_family_installed (fam)) {
                    return "%s 10".printf (fam);
                }
            }
            return "Monospace 10";
        }

        private static bool is_launcher_shortcut_target (string target) {
            return Path.get_basename (target.strip ()) == "pantheon-launcher-trigger";
        }

        public static string? read_launcher_shortcut_from_gsettings () {
            var s = get_gsettings ("io.elementary.settings-daemon.applications");
            if (s == null || !gsettings_has_key ("io.elementary.settings-daemon.applications", "application-shortcuts")) {
                return null;
            }
            var val = s.get_value ("application-shortcuts");
            for (size_t i = 0; i < val.n_children (); i++) {
                var item = val.get_child_value (i);
                string target = item.get_child_value (1).get_string ();
                if (is_launcher_shortcut_target (target)) {
                    var accels = item.get_child_value (3);
                    if (accels.n_children () > 0) {
                        return accels.get_child_value (0).get_string ();
                    }
                }
            }
            return null;
        }

        public static void apply_launcher_shortcut (bool enabled, string shortcut) {
            var s = get_gsettings ("io.elementary.settings-daemon.applications");
            if (s == null || !gsettings_has_key ("io.elementary.settings-daemon.applications", "application-shortcuts")) {
                return;
            }
            var cur = s.get_value ("application-shortcuts");
            var builder = new VariantBuilder (new VariantType ("a(isa{sv}as)"));
            for (size_t i = 0; i < cur.n_children (); i++) {
                var item = cur.get_child_value (i);
                string target = item.get_child_value (1).get_string ();
                if (is_launcher_shortcut_target (target)) {
                    continue;
                }
                builder.add_value (item);
            }
            if (enabled && shortcut.strip ().length > 0) {
                // pantheon-settings-daemon 8.5.0 requires strictly ONE accelerator per tuple
                var dict_b = new VariantBuilder (new VariantType ("a{sv}"));
                var acc_b = new VariantBuilder (new VariantType ("as"));
                acc_b.add ("s", shortcut.strip ());
                builder.add ("(is@a{sv}@as)", 1, "/usr/local/bin/pantheon-launcher-trigger", dict_b.end (), acc_b.end ());
            }
            s.set_value ("application-shortcuts", builder.end ());
        }

        // ---- Caffeine helpers ----

        private static string resolve_local_bin (string name) {
            string local_p = Path.build_filename (Environment.get_home_dir (), ".local", "bin", name);
            if (FileUtils.test (local_p, FileTest.IS_EXECUTABLE)) {
                return local_p;
            }
            return name;
        }

        public static bool is_caffeine_active () {
            string bin = resolve_local_bin ("pantheon-caffeine");
            string out_s = run_sync_stdout ({ bin, "status", "--json" });
            return out_s.contains ("\"active\": true") || out_s.contains ("\"active\":true");
        }

        public static void set_caffeine_active (bool active, int duration_min, string mode) {
            string bin = resolve_local_bin ("pantheon-caffeine");
            if (active) {
                run_detached ({ bin, "on", "--minutes", duration_min.to_string (), "--mode", mode });
            } else {
                run_detached ({ bin, "off" });
            }
        }
    }
}
