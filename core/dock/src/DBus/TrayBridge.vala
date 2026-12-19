/*
 * SPDX-License-Identifier: GPL-3.0
 *
 * Bridges org.kde.StatusNotifierWatcher / org.kde.StatusNotifierItem / com.canonical.dbusmenu
 * into Pantheon Dock so Dock launchers can show a running dot for tray-resident apps and
 * wake their window on single left-click (controlled live via ~/.config/pantheon-plus/settings.conf).
 */

public class Dock.TrayBridge : Object {
    private const string WATCHER_BUS = "org.kde.StatusNotifierWatcher";
    private const string WATCHER_PATH = "/StatusNotifierWatcher";
    private const string WATCHER_IFACE = "org.kde.StatusNotifierWatcher";
    private const string SNI_IFACE = "org.kde.StatusNotifierItem";
    private const string DBUSMENU_IFACE = "com.canonical.dbusmenu";

    private static GLib.Once<TrayBridge> instance;

    public static unowned TrayBridge get_default () {
        return instance.once (() => { return new TrayBridge (); });
    }

    public signal void items_changed ();

    private class TrayItem : Object {
        public string key;
        public string bus_name;
        public string object_path;
        public string unique_owner = "";
        public string id = "";
        public string title = "";
        public string icon_name = "";
        public string category = "";
        public string status = "Active";
        public string menu_path = "";
        public bool item_is_menu = false;
        public bool has_item_is_menu_prop = false;

        public uint32 pid = 0;
        public string proc_comm = "";
        public string proc_exe = "";
        public string parent_comm = "";
        public GenericArray<string> cmdline_tokens = new GenericArray<string> ();

        public bool has_dbusmenu () {
            return menu_path != "" && menu_path != "/";
        }

        public bool is_ayatana_appindicator () {
            return object_path.contains ("/org/ayatana/NotificationItem/") ||
                   object_path.contains ("/org/ayatana/AppIndicator/");
        }

        public bool is_system_indicator () {
            string lid = id.down ();
            string lcomm = proc_comm.down ();
            if (lid == "fcitx" || lid.contains ("fcitx") || lid.contains ("ibus") ||
                lid.contains ("nm-applet") || lid.contains ("blueman") ||
                lcomm == "fcitx" || lcomm == "fcitx5" || lcomm == "ibus-daemon" ||
                lcomm == "nm-applet" || lcomm == "blueman-applet") {
                return true;
            }
            return false;
        }

        public bool prefers_menu_wake () {
            if (item_is_menu) {
                return true;
            }
            if (is_ayatana_appindicator ()) {
                return true;
            }
            if (!has_item_is_menu_prop && has_dbusmenu ()) {
                return true;
            }
            string lid = id.down ();
            string lcomm = proc_comm.down ();
            if (lid.has_prefix ("discord") || lcomm == "discord" ||
                lid == "steam" || lcomm == "steam" || lcomm == "steamwebhelper") {
                return true;
            }
            return false;
        }
    }

    private DBusConnection? connection = null;
    private HashTable<string, TrayItem> items;
    private ulong tray_wake_notify_id = 0;
    private ulong tray_dot_notify_id = 0;
    private uint emit_timeout_id = 0;
    private uint reg_sub_id = 0;
    private uint unreg_sub_id = 0;
    private uint name_sub_id = 0;

    private TrayBridge () {}

    construct {
        items = new HashTable<string, TrayItem> (str_hash, str_equal);
        unowned var settings = DockSettings.get_default ();
        tray_wake_notify_id = settings.notify["dock-tray-wake"].connect (() => schedule_items_changed ());
        tray_dot_notify_id = settings.notify["dock-tray-dot"].connect (() => schedule_items_changed ());
        connect_bus.begin ();
    }

    ~TrayBridge () {
        unowned var settings = DockSettings.get_default ();
        if (tray_wake_notify_id != 0 && SignalHandler.is_connected (settings, tray_wake_notify_id)) {
            SignalHandler.disconnect (settings, tray_wake_notify_id);
        }
        tray_wake_notify_id = 0;
        if (tray_dot_notify_id != 0 && SignalHandler.is_connected (settings, tray_dot_notify_id)) {
            SignalHandler.disconnect (settings, tray_dot_notify_id);
        }
        tray_dot_notify_id = 0;
        if (emit_timeout_id != 0) {
            Source.remove (emit_timeout_id);
            emit_timeout_id = 0;
        }
        if (connection != null) {
            if (reg_sub_id != 0) {
                connection.signal_unsubscribe (reg_sub_id);
            }
            if (unreg_sub_id != 0) {
                connection.signal_unsubscribe (unreg_sub_id);
            }
            if (name_sub_id != 0) {
                connection.signal_unsubscribe (name_sub_id);
            }
        }
    }

    private async void connect_bus () {
        try {
            connection = yield Bus.get (BusType.SESSION);
        } catch (Error e) {
            warning ("TrayBridge: failed to connect to session bus: %s", e.message);
            return;
        }

        reg_sub_id = connection.signal_subscribe (
            null,
            WATCHER_IFACE,
            "StatusNotifierItemRegistered",
            WATCHER_PATH,
            null,
            DBusSignalFlags.NONE,
            (conn, sender, path, iface, sig, parameters) => {
                if (parameters.n_children () >= 1 && parameters.get_child_value (0).is_of_type (VariantType.STRING)) {
                    register_item_spec (parameters.get_child_value (0).get_string ());
                }
            }
        );

        unreg_sub_id = connection.signal_subscribe (
            null,
            WATCHER_IFACE,
            "StatusNotifierItemUnregistered",
            WATCHER_PATH,
            null,
            DBusSignalFlags.NONE,
            (conn, sender, path, iface, sig, parameters) => {
                if (parameters.n_children () >= 1 && parameters.get_child_value (0).is_of_type (VariantType.STRING)) {
                    unregister_item_spec (parameters.get_child_value (0).get_string ());
                }
            }
        );

        name_sub_id = connection.signal_subscribe (
            "org.freedesktop.DBus",
            "org.freedesktop.DBus",
            "NameOwnerChanged",
            "/org/freedesktop/DBus",
            null,
            DBusSignalFlags.NONE,
            (conn, sender, path, iface, sig, parameters) => {
                string name;
                string old_owner;
                string new_owner;
                parameters.get ("(sss)", out name, out old_owner, out new_owner);

                if (name == WATCHER_BUS && new_owner != "") {
                    sync_from_watcher.begin ();
                    return;
                }

                if (new_owner == "") {
                    prune_by_bus_name (name);
                }
            }
        );

        yield sync_from_watcher ();
    }

    private async void sync_from_watcher () {
        if (connection == null) {
            return;
        }

        try {
            var reply = yield connection.call (
                WATCHER_BUS,
                WATCHER_PATH,
                "org.freedesktop.DBus.Properties",
                "Get",
                new Variant ("(ss)", WATCHER_IFACE, "RegisteredStatusNotifierItems"),
                new VariantType ("(v)"),
                DBusCallFlags.NONE,
                3000,
                null
            );

            var arr = reply.get_child_value (0).get_variant ();
            var active_keys = new HashTable<string, bool> (str_hash, str_equal);

            var iter = arr.iterator ();
            string? spec = null;
            while (iter.next ("s", &spec)) {
                if (spec == null) {
                    continue;
                }
                string bus_name;
                string obj_path;
                if (parse_service_spec (spec, out bus_name, out obj_path)) {
                    string key = bus_name + obj_path;
                    active_keys[key] = true;
                    if (!items.contains (key)) {
                        register_item_spec (spec);
                    }
                }
            }

            // Prune items no longer listed by watcher
            var to_remove = new GenericArray<string> ();
            items.foreach ((k, v) => {
                if (!active_keys.contains (k)) {
                    to_remove.add (k);
                }
            });
            if (to_remove.length > 0) {
                for (uint i = 0; i < to_remove.length; i++) {
                    items.remove (to_remove[i]);
                }
                schedule_items_changed ();
            }
        } catch (Error e) {
            debug ("TrayBridge: StatusNotifierWatcher not ready yet: %s", e.message);
        }
    }

    private static bool parse_service_spec (string raw, out string bus_name, out string object_path) {
        bus_name = "";
        object_path = "/StatusNotifierItem";

        string s = raw.strip ();
        if (s == "") {
            return false;
        }

        int slash = s.index_of_char ('/');
        if (slash == 0) {
            return false;
        } else if (slash > 0) {
            bus_name = s.substring (0, slash).strip ();
            // Ayatana/AppIndicator specs often use ":1.118:/org/ayatana/NotificationItem/..."
            while (bus_name.has_suffix (":")) {
                bus_name = bus_name.substring (0, bus_name.length - 1);
            }
            object_path = s.substring (slash);
        } else {
            bus_name = s;
            while (bus_name.has_suffix (":")) {
                bus_name = bus_name.substring (0, bus_name.length - 1);
            }
            object_path = "/StatusNotifierItem";
        }
        return bus_name != "";
    }

    private void register_item_spec (string spec) {
        string bus_name;
        string object_path;
        if (!parse_service_spec (spec, out bus_name, out object_path)) {
            return;
        }

        string key = bus_name + object_path;
        var item = items[key];
        if (item == null) {
            item = new TrayItem ();
            item.key = key;
            item.bus_name = bus_name;
            item.object_path = object_path;
            if (bus_name.has_prefix (":")) {
                item.unique_owner = bus_name;
            }
            items[key] = item;
        }

        inspect_item.begin (item);
    }

    private void unregister_item_spec (string spec) {
        string bus_name;
        string object_path;
        if (!parse_service_spec (spec, out bus_name, out object_path)) {
            return;
        }

        string key = bus_name + object_path;
        if (items.remove (key)) {
            schedule_items_changed ();
        }
    }

    private void prune_by_bus_name (string dead_name) {
        var to_remove = new GenericArray<string> ();
        items.foreach ((k, item) => {
            if (item.bus_name == dead_name || item.unique_owner == dead_name) {
                to_remove.add (k);
            }
        });

        if (to_remove.length > 0) {
            for (uint i = 0; i < to_remove.length; i++) {
                items.remove (to_remove[i]);
            }
            schedule_items_changed ();
        }
    }

    private async void inspect_item (TrayItem item) {
        if (connection == null) {
            return;
        }

        // Resolve unique owner if bus_name is well-known
        if (!item.bus_name.has_prefix (":")) {
            try {
                var owner_reply = yield connection.call (
                    "org.freedesktop.DBus",
                    "/org/freedesktop/DBus",
                    "org.freedesktop.DBus",
                    "GetNameOwner",
                    new Variant ("(s)", item.bus_name),
                    new VariantType ("(s)"),
                    DBusCallFlags.NONE,
                    2000,
                    null
                );
                item.unique_owner = owner_reply.get_child_value (0).get_string ();
            } catch (Error e) {
                // Bus name vanished already
                if (items[item.key] == item) {
                    items.remove (item.key);
                    schedule_items_changed ();
                }
                return;
            }
        }

        // Query PID and /proc metadata
        try {
            var pid_reply = yield connection.call (
                "org.freedesktop.DBus",
                "/org/freedesktop/DBus",
                "org.freedesktop.DBus",
                "GetConnectionUnixProcessID",
                new Variant ("(s)", item.bus_name),
                new VariantType ("(u)"),
                DBusCallFlags.NONE,
                2000,
                null
            );
            item.pid = pid_reply.get_child_value (0).get_uint32 ();
            populate_proc_info (item);
        } catch (Error e) {
            debug ("TrayBridge: GetConnectionUnixProcessID failed for %s: %s", item.bus_name, e.message);
        }

        // Query SNI properties
        try {
            var reply = yield connection.call (
                item.bus_name,
                item.object_path,
                "org.freedesktop.DBus.Properties",
                "GetAll",
                new Variant ("(s)", SNI_IFACE),
                new VariantType ("(a{sv})"),
                DBusCallFlags.NONE,
                3000,
                null
            );

            var dict = reply.get_child_value (0);
            var iter = dict.iterator ();
            string? k = null;
            Variant? v = null;
            while (iter.next ("{sv}", &k, &v)) {
                if (k != null && v != null) {
                    apply_sni_property (item, k, v);
                }
            }
        } catch (Error e) {
            if (e is DBusError.SERVICE_UNKNOWN || e is DBusError.NAME_HAS_NO_OWNER || e is DBusError.UNKNOWN_OBJECT) {
                if (items[item.key] == item) {
                    items.remove (item.key);
                    schedule_items_changed ();
                }
                return;
            }

            // Fallback to individual Get calls
            string[] props = { "Id", "Title", "IconName", "ItemIsMenu", "Menu", "Status", "Category" };
            foreach (var prop in props) {
                try {
                    var r = yield connection.call (
                        item.bus_name,
                        item.object_path,
                        "org.freedesktop.DBus.Properties",
                        "Get",
                        new Variant ("(ss)", SNI_IFACE, prop),
                        new VariantType ("(v)"),
                        DBusCallFlags.NONE,
                        1500,
                        null
                    );
                    apply_sni_property (item, prop, r.get_child_value (0).get_variant ());
                } catch (Error prop_err) {
                    // optional property
                }
            }
        }

        if (items[item.key] == item) {
            schedule_items_changed ();
        }
    }

    private static void apply_sni_property (TrayItem item, string key, Variant val) {
        switch (key) {
            case "Id":
                if (val.is_of_type (VariantType.STRING)) {
                    item.id = val.get_string ();
                }
                break;
            case "Title":
                if (val.is_of_type (VariantType.STRING)) {
                    item.title = val.get_string ();
                }
                break;
            case "IconName":
                if (val.is_of_type (VariantType.STRING)) {
                    item.icon_name = val.get_string ();
                }
                break;
            case "Category":
                if (val.is_of_type (VariantType.STRING)) {
                    item.category = val.get_string ();
                }
                break;
            case "Status":
                if (val.is_of_type (VariantType.STRING)) {
                    item.status = val.get_string ();
                }
                break;
            case "ItemIsMenu":
                if (val.is_of_type (VariantType.BOOLEAN)) {
                    item.item_is_menu = val.get_boolean ();
                    item.has_item_is_menu_prop = true;
                }
                break;
            case "Menu":
                if (val.is_of_type (VariantType.OBJECT_PATH) || val.is_of_type (VariantType.STRING)) {
                    item.menu_path = val.get_string ();
                }
                break;
        }
    }

    private static void populate_proc_info (TrayItem item) {
        if (item.pid == 0) {
            return;
        }

        item.proc_comm = read_proc_comm (item.pid);
        item.proc_exe = read_proc_exe_basename (item.pid);
        item.cmdline_tokens = new GenericArray<string> ();
        collect_proc_cmdline_tokens (item.pid, item.cmdline_tokens);

        // Walk up parent PID (up to 2 levels if parent is wrapper/runtime helper)
        uint32 cur_pid = item.pid;
        for (int depth = 0; depth < 2; depth++) {
            uint32 ppid = read_proc_ppid (cur_pid);
            if (ppid <= 1) {
                break;
            }
            string pcomm = read_proc_comm (ppid);
            string lp = pcomm.down ();
            if (lp == "" || lp == "systemd" || lp == "init" || lp == "gala" || lp == "gnome-shell") {
                break;
            }
            if (item.parent_comm == "") {
                item.parent_comm = pcomm;
            }
            collect_proc_cmdline_tokens (ppid, item.cmdline_tokens);
            if (lp == "pv-adverb" || lp == "bwrap" || lp == "srt-bwrap" ||
                lp == "sh" || lp == "bash" || lp == "env" || lp == "electron") {
                cur_pid = ppid;
                continue;
            }
            break;
        }
    }

    private static string read_proc_comm (uint32 pid) {
        try {
            string contents;
            if (FileUtils.get_contents ("/proc/%u/comm".printf (pid), out contents)) {
                return contents.strip ();
            }
        } catch (Error e) {
            // process may have exited
        }
        return "";
    }

    private static string read_proc_exe_basename (uint32 pid) {
        try {
            string target = FileUtils.read_link ("/proc/%u/exe".printf (pid));
            if (target != "") {
                if (target.has_suffix (" (deleted)")) {
                    target = target.substring (0, target.length - 10);
                }
                return Path.get_basename (target);
            }
        } catch (Error e) {
            // unreadable or exited
        }
        return "";
    }

    private static uint32 read_proc_ppid (uint32 pid) {
        try {
            string stat_str;
            if (FileUtils.get_contents ("/proc/%u/stat".printf (pid), out stat_str)) {
                int rparen = stat_str.last_index_of_char (')');
                if (rparen > 0 && rparen + 2 < stat_str.length) {
                    string rest = stat_str.substring (rparen + 2).strip ();
                    string[] fields = rest.split (" ");
                    if (fields.length >= 2) {
                        return (uint32) uint64.parse (fields[1]);
                    }
                }
            }
        } catch (Error e) {
            // ignore
        }
        return 0;
    }

    private static void collect_proc_cmdline_tokens (uint32 pid, GenericArray<string> tokens) {
        try {
            uint8[] raw;
            if (!FileUtils.get_data ("/proc/%u/cmdline".printf (pid), out raw) || raw.length == 0) {
                return;
            }

            var sb = new StringBuilder ();
            int arg_idx = 0;
            for (int i = 0; i < raw.length && arg_idx < 8; i++) {
                if (raw[i] == 0) {
                    if (sb.len > 0) {
                        extract_path_tokens (sb.str, tokens);
                        sb.truncate (0);
                        arg_idx++;
                    }
                } else {
                    sb.append_c ((char) raw[i]);
                }
            }
            if (sb.len > 0 && arg_idx < 8) {
                extract_path_tokens (sb.str, tokens);
            }
        } catch (Error e) {
            // ignore
        }
    }

    private static void extract_path_tokens (string arg, GenericArray<string> tokens) {
        string cleaned = arg.strip ();
        if (cleaned == "" || cleaned.has_prefix ("-")) {
            return;
        }

        // Handle both Unix '/' and Windows '\' paths (for Wine/Proton apps)
        string normalized = cleaned.replace ("\\", "/").replace ("\"", "").replace ("'", "");
        string[] parts = normalized.split ("/");
        // Only take the basename (last segment) and, if meaningful, one non-generic parent folder.
        int added = 0;
        for (int i = parts.length - 1; i >= 0 && added < 2; i--) {
            string seg = parts[i].strip ();
            if (seg == "" || seg.has_prefix (".")) {
                continue;
            }
            if (added == 0) {
                add_normalized_variants (seg, tokens);
                added++;
            } else {
                // Skip container directories like /opt/apps/.../files/corplink or /usr/bin/...
                string lseg = seg.down ();
                if (!is_generic_token (lseg)) {
                    add_normalized_variants (seg, tokens);
                }
                added++;
            }
        }
    }

    private void schedule_items_changed () {
        if (emit_timeout_id != 0) {
            return;
        }
        emit_timeout_id = Timeout.add (25, () => {
            emit_timeout_id = 0;
            items_changed ();
            return Source.REMOVE;
        });
    }

    public bool has_active_tray_item (DesktopAppInfo app_info) {
        return find_matching_item (app_info) != null;
    }

    public bool wake_app (DesktopAppInfo app_info) {
        var item = find_matching_item (app_info);
        if (item == null || connection == null) {
            return false;
        }

        wake_item.begin (item);
        return true;
    }

    public bool quit_app (DesktopAppInfo app_info) {
        var item = find_matching_item (app_info);
        if (item == null || connection == null) {
            return false;
        }

        quit_item.begin (item);
        return true;
    }

    private TrayItem? find_matching_item (DesktopAppInfo app_info) {
        var primary_tokens = new GenericArray<string> ();
        var name_tokens = new GenericArray<string> ();
        extract_app_tokens (app_info, primary_tokens, name_tokens);
        if (primary_tokens.length == 0 && name_tokens.length == 0) {
            return null;
        }

        string raw_desktop_id = (app_info.get_id () ?? "").down ();
        bool app_is_system_indicator = raw_desktop_id.contains ("fcitx") ||
                                       raw_desktop_id.contains ("ibus") ||
                                       raw_desktop_id.contains ("nm-") ||
                                       raw_desktop_id.contains ("blueman");

        TrayItem? best_item = null;
        int best_score = 0;

        items.foreach ((k, item) => {
            if (item.is_system_indicator () && !app_is_system_indicator) {
                return;
            }

            int score = score_match (primary_tokens, name_tokens, item);
            if (score > best_score) {
                best_score = score;
                best_item = item;
            }
        });

        return best_score >= 55 ? best_item : null;
    }

    private static void extract_app_tokens (
        DesktopAppInfo app_info,
        GenericArray<string> primary_tokens,
        GenericArray<string> name_tokens
    ) {
        // 1. Desktop ID stem (e.g., qq.desktop -> qq; com.valvesoftware.Steam -> steam)
        string? desktop_id = app_info.get_id ();
        if (desktop_id != null && desktop_id != "") {
            string stem = desktop_id;
            if (stem.has_suffix (".desktop")) {
                stem = stem.substring (0, stem.length - 8);
            }
            add_normalized_variants (stem, primary_tokens);

            if ("." in stem) {
                string[] segs = stem.split (".");
                for (int i = segs.length - 1; i >= 0; i--) {
                    string seg = segs[i].down ();
                    if (seg != "desktop" && seg != "app" && seg != "client" && !is_generic_token (seg)) {
                        add_normalized_variants (seg, primary_tokens);
                        break;
                    }
                }
            }
        }

        // 2. StartupWMClass
        string? wm_class = app_info.get_startup_wm_class ();
        if (wm_class != null && wm_class != "") {
            add_normalized_variants (wm_class, primary_tokens);
        }

        // 3. Exec command & path arguments (handles wrapper scripts and Wine/Proton launchers)
        string? exec_str = app_info.get_string ("Exec");
        if (exec_str != null && exec_str != "") {
            try {
                string[] argv;
                if (Shell.parse_argv (exec_str, out argv)) {
                    for (int i = 0; i < argv.length && i < 6; i++) {
                        string arg = argv[i].strip ();
                        if (arg == "" || arg.has_prefix ("%") || arg.has_prefix ("-")) {
                            continue;
                        }
                        if ("=" in arg && !("/" in arg) && !("\\" in arg)) {
                            continue;
                        }
                        extract_path_tokens (arg, primary_tokens);
                    }
                }
            } catch (Error e) {
                string? exe = app_info.get_executable ();
                if (exe != null) {
                    extract_path_tokens (exe, primary_tokens);
                }
            }
        }

        // 4. Icon name
        string? icon_str = app_info.get_string ("Icon");
        if (icon_str != null && icon_str != "") {
            string icon_base = Path.get_basename (icon_str);
            if (icon_base.has_suffix (".png") || icon_base.has_suffix (".svg") || icon_base.has_suffix (".xpm")) {
                icon_base = icon_base.substring (0, icon_base.length - 4);
            }
            add_normalized_variants (icon_base, primary_tokens);
        }

        // 5. Name & DisplayName (stored separately so generic display names never match cmdline dirs)
        string? raw_name = app_info.get_string ("Name");
        if (raw_name != null && raw_name != "") {
            add_normalized_variants (raw_name, name_tokens);
        }
        string? disp_name = app_info.get_display_name ();
        if (disp_name != null && disp_name != "") {
            add_normalized_variants (disp_name, name_tokens);
        }

        // Well-known cross-name aliases (e.g., Feishu/Lark, FeiLian/Corplink)
        add_known_aliases (primary_tokens);
    }

    private static void add_known_aliases (GenericArray<string> tokens) {
        bool has_feishu = array_contains (tokens, "feishu") || array_contains (tokens, "bytedance-feishu");
        bool has_lark = array_contains (tokens, "lark") || array_contains (tokens, "larksuite");
        if (has_feishu) {
            add_unique_token ("lark", tokens);
            add_unique_token ("feishu", tokens);
        } else if (has_lark) {
            add_unique_token ("feishu", tokens);
        }

        if (array_contains (tokens, "corplink") || array_contains (tokens, "feilian")) {
            add_unique_token ("corplink", tokens);
            add_unique_token ("feilian", tokens);
        }
    }

    private static bool is_placeholder_status_icon_id (string tok) {
        if (tok.has_prefix ("chrome_status_icon") ||
            tok.has_prefix ("chromium_status_icon") ||
            tok.has_prefix ("electron_status_icon") ||
            tok.has_prefix ("status_icon")) {
            return true;
        }
        return false;
    }

    private static void add_normalized_variants (string raw, GenericArray<string> list) {
        string base_tok = raw.strip ().down ();
        if (base_tok == "" || is_placeholder_status_icon_id (base_tok)) {
            return;
        }

        add_unique_token (base_tok, list);

        // Strip common binary / wrapper / icon suffixes
        string[] suffixes = {
            ".desktop", ".exe", ".bin", ".sh", ".appimage",
            "-igpu", "-dgpu", "-wayland", "-x11", "-bin", "-wrapper", "-desktop",
            "-stable", "-beta", "-dev", "-canary",
            "-symbolic", "_tray_mono", "_tray", "-tray", "-panel",
            "webhelper", "-helper", "_helper"
        };

        string cur = base_tok;
        bool changed = true;
        while (changed) {
            changed = false;
            foreach (var suf in suffixes) {
                if (cur.has_suffix (suf) && cur.length > suf.length + 1) {
                    cur = cur.substring (0, cur.length - suf.length);
                    add_unique_token (cur, list);
                    changed = true;
                }
            }
        }

        // Electron style: "Antigravity_status_icon_1" -> "antigravity"
        // (Generic "chrome_status_icon_1" was already filtered out above so Electron apps
        // never falsely match Google Chrome.)
        int si = cur.index_of ("_status_icon");
        if (si >= 2) {
            add_unique_token (cur.substring (0, si), list);
        }
        int si2 = cur.index_of ("-status-icon");
        if (si2 >= 2) {
            add_unique_token (cur.substring (0, si2), list);
        }

        // Prefix "linux" like "linuxqq" -> "qq"
        if (cur.has_prefix ("linux") && cur.length >= 7) {
            add_unique_token (cur.substring (5), list);
        }

        // Trailing single digit like "discord1" -> "discord"
        if (cur.length >= 4 && cur[cur.length - 1].isdigit ()) {
            int end = cur.length - 1;
            while (end > 2 && cur[end - 1].isdigit ()) {
                end--;
            }
            add_unique_token (cur.substring (0, end), list);
        }
    }

    private static void add_unique_token (string tok, GenericArray<string> list) {
        string t = tok.strip ();
        if (t.length < 2 || is_generic_token (t)) {
            return;
        }
        for (uint i = 0; i < list.length; i++) {
            if (list[i] == t) {
                return;
            }
        }
        list.add (t);
    }

    private static bool is_generic_token (string t) {
        if (t.has_prefix (".")) {
            return true;
        }
        string? uname = Environment.get_user_name ();
        if (uname != null && t == uname.down ()) {
            return true;
        }
        switch (t) {
            case "env":
            case "sh":
            case "bash":
            case "zsh":
            case "fish":
            case "python":
            case "python3":
            case "java":
            case "node":
            case "electron":
            case "flatpak":
            case "snap":
            case "wine":
            case "wine64":
            case "proton":
            case "steam-runtime":
            case "steamrt64":
            case "pv-adverb":
            case "bwrap":
            case "app":
            case "apps":
            case "desktop":
            case "application":
            case "default":
            case "linux":
            case "org":
            case "com":
            case "net":
            case "io":
            case "gtk":
            case "qt":
            case "usr":
            case "bin":
            case "opt":
            case "home":
            case "local":
            case "share":
            case "lib":
            case "pfx":
            case "drive_c":
            case "exec":
            case "run":
            case "start":
            case "launcher":
            case "status":
            case "icon":
            case "status_icon":
            case "status_icon_0":
            case "chrome_status_icon_1":
            case "tray":
            case "menu":
            case "client":
            case "helper":
            case "service":
            case "daemon":
            case "gala":
            case "systemd":
            case "public":
            case "files":
            case "file":
            case "res":
            case "resources":
            case "data":
            case "sbin":
            case "libexec":
            case "lib64":
            case "src":
            case "dist":
            case "build":
            case "release":
            case "debug":
            case "runtime":
            case "program":
            case "chrome":
            case "chromium":
            case "browser":
            case "editor":
            case "terminal":
            case "settings":
            case "system":
            case "manager":
            case "monitor":
            case "window":
            case "tools":
            case "utils":
            case "common":
            case "core":
            case "main":
            case "host":
            case "agent":
            case "plugin":
            case "module":
            case "server":
            case "worker":
            case "gui":
            case "cli":
            case "ui":
            case "current":
            case "latest":
            case "version":
            case "stable":
            case "beta":
            case "nightly":
            case "canary":
            case "x64":
            case "amd64":
            case "x86_64":
                return true;
            default:
                return false;
        }
    }

    private static int score_match (
        GenericArray<string> primary_tokens,
        GenericArray<string> name_tokens,
        TrayItem item
    ) {
        var id_tokens = new GenericArray<string> ();
        add_normalized_variants (item.id, id_tokens);

        var comm_tokens = new GenericArray<string> ();
        add_normalized_variants (item.proc_comm, comm_tokens);

        var exe_tokens = new GenericArray<string> ();
        add_normalized_variants (item.proc_exe, exe_tokens);

        var title_tokens = new GenericArray<string> ();
        add_normalized_variants (item.title, title_tokens);

        var icon_tokens = new GenericArray<string> ();
        add_normalized_variants (item.icon_name, icon_tokens);

        var parent_tokens = new GenericArray<string> ();
        add_normalized_variants (item.parent_comm, parent_tokens);

        int best = 0;

        for (uint i = 0; i < primary_tokens.length; i++) {
            string tok = primary_tokens[i];
            int s = 0;

            if (array_contains (id_tokens, tok)) {
                s = int.max (s, 100);
            }
            if (array_contains (comm_tokens, tok)) {
                s = int.max (s, 95);
            }
            if (array_contains (exe_tokens, tok)) {
                s = int.max (s, 90);
            }
            if (array_contains (title_tokens, tok)) {
                s = int.max (s, 85);
            }
            if (array_contains (icon_tokens, tok)) {
                s = int.max (s, 75);
            }
            if (array_contains (parent_tokens, tok)) {
                s = int.max (s, 65);
            }
            if (array_contains (item.cmdline_tokens, tok)) {
                s = int.max (s, 60);
            }

            // Word-boundary prefix match for primary tokens >= 3 chars (e.g., "steam" in "steam_tray")
            if (s == 0 && tok.length >= 3) {
                string lid = is_placeholder_status_icon_id (item.id.down ()) ? "" : item.id.down ();
                if ((lid != "" && has_prefix_boundary (lid, tok)) ||
                    has_prefix_boundary (item.proc_comm.down (), tok) ||
                    has_prefix_boundary (item.proc_exe.down (), tok) ||
                    has_prefix_boundary (item.title.down (), tok)) {
                    s = 55;
                }
            }

            if (s > best) {
                best = s;
            }
        }

        // Display-name tokens are only matched against explicit item identity fields
        // (never against cmdline directory segments, preventing e.g. "Files" matching ".../files/corplink").
        for (uint i = 0; i < name_tokens.length; i++) {
            string tok = name_tokens[i];
            int s = 0;

            if (array_contains (id_tokens, tok)) {
                s = int.max (s, 95);
            }
            if (array_contains (comm_tokens, tok)) {
                s = int.max (s, 90);
            }
            if (array_contains (exe_tokens, tok)) {
                s = int.max (s, 85);
            }
            if (array_contains (title_tokens, tok)) {
                s = int.max (s, 80);
            }

            if (s > best) {
                best = s;
            }
        }

        return best;
    }

    private static bool array_contains (GenericArray<string> arr, string needle) {
        for (uint i = 0; i < arr.length; i++) {
            if (arr[i] == needle) {
                return true;
            }
        }
        return false;
    }

    private static bool has_prefix_boundary (string haystack, string prefix) {
        if (!haystack.has_prefix (prefix)) {
            return false;
        }
        if (haystack.length == prefix.length) {
            return true;
        }
        char next = haystack[prefix.length];
        return next == '_' || next == '-' || next == ' ' || next == '.' || next.isdigit ();
    }

    private async void wake_item (TrayItem item) {
        if (connection == null) {
            return;
        }

        if (item.prefers_menu_wake () && item.has_dbusmenu ()) {
            bool woken = yield try_wake_via_dbusmenu (item);
            if (woken) {
                return;
            }
            yield try_sni_activate (item);
            return;
        }

        bool activated = yield try_sni_activate (item);
        if (!activated && item.has_dbusmenu ()) {
            yield try_wake_via_dbusmenu (item);
        }
    }

    private async bool try_sni_activate (TrayItem item) {
        if (connection == null) {
            return false;
        }
        try {
            yield connection.call (
                item.bus_name,
                item.object_path,
                SNI_IFACE,
                "Activate",
                new Variant ("(ii)", 0, 0),
                null,
                DBusCallFlags.NONE,
                3000,
                null
            );
            return true;
        } catch (Error e) {
            debug ("TrayBridge: Activate failed for %s%s: %s", item.bus_name, item.object_path, e.message);
            return false;
        }
    }

    private async bool try_wake_via_dbusmenu (TrayItem item) {
        if (connection == null || !item.has_dbusmenu ()) {
            return false;
        }

        // Best-effort AboutToShow(0) so lazy menus populate
        try {
            yield connection.call (
                item.bus_name,
                item.menu_path,
                DBUSMENU_IFACE,
                "AboutToShow",
                new Variant ("(i)", 0),
                new VariantType ("(b)"),
                DBusCallFlags.NONE,
                1000,
                null
            );
        } catch (Error e) {
            // Optional method
        }

        try {
            var args = new Variant.tuple ({
                new Variant.int32 (0),
                new Variant.int32 (2),
                new Variant.strv ({ "label", "enabled", "visible", "type" })
            });

            var reply = yield connection.call (
                item.bus_name,
                item.menu_path,
                DBUSMENU_IFACE,
                "GetLayout",
                args,
                new VariantType ("(u(ia{sv}av))"),
                DBusCallFlags.NONE,
                3000,
                null
            );

            var root_node = reply.get_child_value (1);
            int32 target_id = find_wake_menu_item_id (root_node);
            if (target_id < 0) {
                return false;
            }

            uint32 timestamp = (uint32) ((get_monotonic_time () / 1000) & 0xFFFFFFFF);
            var event_args = new Variant.tuple ({
                new Variant.int32 (target_id),
                new Variant.string ("clicked"),
                new Variant.variant (new Variant.int32 (0)),
                new Variant.uint32 (timestamp)
            });

            yield connection.call (
                item.bus_name,
                item.menu_path,
                DBUSMENU_IFACE,
                "Event",
                event_args,
                null,
                DBusCallFlags.NONE,
                3000,
                null
            );
            return true;
        } catch (Error e) {
            debug ("TrayBridge: DBusMenu wake failed for %s%s: %s", item.bus_name, item.menu_path, e.message);
            return false;
        }
    }

    private static int32 find_wake_menu_item_id (Variant root_node) {
        int32 best_id = -1;
        int best_priority = 0;

        scan_menu_node (root_node, 0, ref best_id, ref best_priority);
        return best_id;
    }

    private static void scan_menu_node (Variant v, int depth, ref int32 best_id, ref int best_priority) {
        Variant cur = v.is_of_type (VariantType.VARIANT) ? v.get_variant () : v;
        if (!cur.is_container () || cur.n_children () < 3) {
            return;
        }

        int32 id = cur.get_child_value (0).get_int32 ();
        var props_v = cur.get_child_value (1);
        var children_v = cur.get_child_value (2);

        if (depth > 0) {
            string label = "";
            string item_type = "standard";
            bool enabled = true;
            bool visible = true;

            var iter = props_v.iterator ();
            string? k = null;
            Variant? val = null;
            while (iter.next ("{sv}", &k, &val)) {
                if (k == null || val == null) {
                    continue;
                }
                switch (k) {
                    case "label":
                        if (val.is_of_type (VariantType.STRING)) {
                            label = val.get_string ();
                        }
                        break;
                    case "type":
                        if (val.is_of_type (VariantType.STRING)) {
                            item_type = val.get_string ();
                        }
                        break;
                    case "enabled":
                        if (val.is_of_type (VariantType.BOOLEAN)) {
                            enabled = val.get_boolean ();
                        }
                        break;
                    case "visible":
                        if (val.is_of_type (VariantType.BOOLEAN)) {
                            visible = val.get_boolean ();
                        }
                        break;
                }
            }

            if (enabled && visible && item_type != "separator" && label != "") {
                int prio = score_wake_menu_label (label);
                if (depth > 1 && prio > 0) {
                    prio -= 10;
                }
                if (prio > best_priority) {
                    best_priority = prio;
                    best_id = id;
                }
            }
        }

        if (depth < 2 && children_v.is_container ()) {
            var child_iter = children_v.iterator ();
            Variant? child = null;
            while ((child = child_iter.next_value ()) != null) {
                scan_menu_node (child, depth + 1, ref best_id, ref best_priority);
            }
        }
    }

    private static string clean_menu_label (string raw) {
        var sb = new StringBuilder ();
        for (int i = 0; i < raw.length; i++) {
            if (raw[i] == '_') {
                if (i + 1 < raw.length && raw[i + 1] == '_') {
                    sb.append_c ('_');
                    i++;
                }
            } else {
                sb.append_c (raw[i]);
            }
        }
        return sb.str.strip ().down ();
    }

    private static int score_wake_menu_label (string raw_label) {
        string label = clean_menu_label (raw_label);
        if (label == "") {
            return 0;
        }

        // Strict blacklist: NEVER trigger destructive, quit, settings, mute, or VR actions
        string[] blacklist = {
            "quit", "exit", "logout", "log out", "sign out", "close",
            "setting", "preference", "configure", "config",
            "mute", "deafen", "restart", "reload", "reboot", "shutdown",
            "delete", "remove", "uninstall", "clear", "reset",
            "disconnect", "disable", "stop", "pause",
            "help", "about", "update", "big picture", "steamvr",
            "退出", "关闭", "注销", "登出", "设置", "首选项", "配置",
            "静音", "重启", "重新启动", "删除", "卸载", "断开",
            "停止", "暂停", "帮助", "关于", "更新", "大屏幕"
        };
        foreach (var bad in blacklist) {
            if (label.contains (bad)) {
                return 0;
            }
        }

        // Tier 1: Explicit show / open / restore / main window actions
        if (label == "show" || label == "open" || label == "main" || label == "restore" ||
            label == "显示" || label == "打开" || label == "主界面" || label == "主窗口" || label == "恢复") {
            return 100;
        }

        string[] tier1_substrings = {
            "show ", "open ", "restore ", "main window", "unhide", "bring to front", "activate",
            "显示主", "打开主", "显示窗口", "打开窗口", "主界面", "主窗口", "唤起", "显示", "打开", "恢复"
        };
        foreach (var good in tier1_substrings) {
            if (label.contains (good)) {
                return 90;
            }
        }

        // Tier 2: Primary view items (e.g., Steam's Library / Store / Friends)
        if (label == "library" || label == "库" || label == "收藏库") {
            return 70;
        }
        if (label == "home" || label == "主页" || label == "首页") {
            return 65;
        }
        if (label == "store" || label == "商店") {
            return 60;
        }
        if (label == "friends" || label == "好友") {
            return 55;
        }

        return 0;
    }

    [CCode (cname = "kill", cheader_filename = "signal.h")]
    private extern static int posix_kill (int pid, int sig);

    private async void quit_item (TrayItem item) {
        if (connection == null) {
            return;
        }

        if (item.has_dbusmenu ()) {
            bool quit_ok = yield try_quit_via_dbusmenu (item);
            if (quit_ok) {
                return;
            }
        }

        if (item.pid > 1) {
            posix_kill ((int) item.pid, 15);
        }
    }

    private async bool try_quit_via_dbusmenu (TrayItem item) {
        if (connection == null || !item.has_dbusmenu ()) {
            return false;
        }

        try {
            yield connection.call (
                item.bus_name,
                item.menu_path,
                DBUSMENU_IFACE,
                "AboutToShow",
                new Variant ("(i)", 0),
                new VariantType ("(b)"),
                DBusCallFlags.NONE,
                1000,
                null
            );
        } catch (Error e) {
            // Optional
        }

        try {
            var args = new Variant.tuple ({
                new Variant.int32 (0),
                new Variant.int32 (2),
                new Variant.strv ({ "label", "enabled", "visible", "type" })
            });

            var reply = yield connection.call (
                item.bus_name,
                item.menu_path,
                DBUSMENU_IFACE,
                "GetLayout",
                args,
                new VariantType ("(u(ia{sv}av))"),
                DBusCallFlags.NONE,
                3000,
                null
            );

            var root_node = reply.get_child_value (1);
            int32 best_id = -1;
            int best_prio = 0;
            scan_quit_menu_node (root_node, 0, ref best_id, ref best_prio);
            if (best_id < 0) {
                return false;
            }

            uint32 timestamp = (uint32) ((get_monotonic_time () / 1000) & 0xFFFFFFFF);
            var event_args = new Variant.tuple ({
                new Variant.int32 (best_id),
                new Variant.string ("clicked"),
                new Variant.variant (new Variant.int32 (0)),
                new Variant.uint32 (timestamp)
            });

            yield connection.call (
                item.bus_name,
                item.menu_path,
                DBUSMENU_IFACE,
                "Event",
                event_args,
                null,
                DBusCallFlags.NONE,
                3000,
                null
            );
            return true;
        } catch (Error e) {
            debug ("TrayBridge: DBusMenu quit failed for %s%s: %s", item.bus_name, item.menu_path, e.message);
            return false;
        }
    }

    private static void scan_quit_menu_node (Variant v, int depth, ref int32 best_id, ref int best_priority) {
        Variant cur = v.is_of_type (VariantType.VARIANT) ? v.get_variant () : v;
        if (!cur.is_container () || cur.n_children () < 3) {
            return;
        }

        int32 id = cur.get_child_value (0).get_int32 ();
        var props_v = cur.get_child_value (1);
        var children_v = cur.get_child_value (2);

        if (depth > 0) {
            string label = "";
            string item_type = "standard";
            bool enabled = true;
            bool visible = true;

            var iter = props_v.iterator ();
            string? k = null;
            Variant? val = null;
            while (iter.next ("{sv}", &k, &val)) {
                if (k == null || val == null) {
                    continue;
                }
                switch (k) {
                    case "label":
                        if (val.is_of_type (VariantType.STRING)) {
                            label = val.get_string ();
                        }
                        break;
                    case "type":
                        if (val.is_of_type (VariantType.STRING)) {
                            item_type = val.get_string ();
                        }
                        break;
                    case "enabled":
                        if (val.is_of_type (VariantType.BOOLEAN)) {
                            enabled = val.get_boolean ();
                        }
                        break;
                    case "visible":
                        if (val.is_of_type (VariantType.BOOLEAN)) {
                            visible = val.get_boolean ();
                        }
                        break;
                }
            }

            if (enabled && visible && item_type != "separator" && label != "") {
                string clean = clean_menu_label (label);
                int prio = 0;
                if (clean == "quit" || clean == "exit" || clean == "退出" || clean == "退出应用" || clean == "退出程序") {
                    prio = 100;
                } else if (clean.has_prefix ("quit ") || clean.has_prefix ("exit ") ||
                           clean.has_prefix ("退出") || clean.contains ("完全退出")) {
                    prio = 85;
                }
                if (depth > 1 && prio > 0) {
                    prio -= 10;
                }
                if (prio > best_priority) {
                    best_priority = prio;
                    best_id = id;
                }
            }
        }

        if (depth < 2 && children_v.is_container ()) {
            var child_iter = children_v.iterator ();
            Variant? child = null;
            while ((child = child_iter.next_value ()) != null) {
                scan_quit_menu_node (child, depth + 1, ref best_id, ref best_priority);
            }
        }
    }
}
