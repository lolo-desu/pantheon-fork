/*
 * Per-StatusNotifierItem GTK3 Wingpanel.Indicator implementation (wingpanel 8.0.x)
 * Renders uniform 16px monochrome symbolic icons adapting to dark/light Wingpanel style.
 * SPDX-License-Identifier: MIT
 */

namespace Tray {
    internal class UserIconTheme : Object {
        private static UserIconTheme? instance = null;

        public signal void changed ();

        private GLib.Settings? iface_settings = null;
        private Gtk.IconTheme custom_theme;
        private string active_theme_name = "";

        private UserIconTheme () {
            custom_theme = new Gtk.IconTheme ();

            unowned var schema_source = SettingsSchemaSource.get_default ();
            if (schema_source != null) {
                var schema = schema_source.lookup ("org.gnome.desktop.interface", true);
                if (schema != null && schema.has_key ("icon-theme")) {
                    iface_settings = new GLib.Settings ("org.gnome.desktop.interface");
                    iface_settings.changed["icon-theme"].connect (() => {
                        sync_theme_name ();
                        changed ();
                    });
                }
            }

            sync_theme_name ();
        }

        public static UserIconTheme get_default () {
            if (instance == null) {
                instance = new UserIconTheme ();
            }
            return instance;
        }

        private void sync_theme_name () {
            string name = "";
            if (iface_settings != null) {
                name = iface_settings.get_string ("icon-theme").strip ();
            }
            if (name == "") {
                name = "elementary";
            }
            if (name != active_theme_name) {
                active_theme_name = name;
                custom_theme.set_custom_theme (name);
            }
        }

        private bool apply_from_theme (
            Gtk.IconTheme theme,
            Gtk.Image image,
            string name,
            int pixel_size,
            int scale,
            bool prefer_symbolic
        ) {
            string[] candidates;
            if (prefer_symbolic && !name.has_suffix ("-symbolic")) {
                candidates = { name + "-symbolic", name };
            } else {
                candidates = { name };
            }

            foreach (var cand in candidates) {
                bool is_sym = cand.has_suffix ("-symbolic");
                var flags = is_sym
                    ? (Gtk.IconLookupFlags.FORCE_SYMBOLIC | Gtk.IconLookupFlags.FORCE_SIZE)
                    : Gtk.IconLookupFlags.FORCE_SIZE;
                var info = theme.lookup_icon_for_scale (cand, pixel_size, scale, flags);
                if (info == null) {
                    continue;
                }
                try {
                    Gdk.Pixbuf? pb = null;
                    if (is_sym) {
                        bool was_sym = false;
                        pb = info.load_symbolic_for_context (image.get_style_context (), out was_sym);
                    } else {
                        pb = info.load_icon ();
                    }
                    if (pb != null) {
                        var surface = Gdk.cairo_surface_create_from_pixbuf (pb, scale, image.get_window ());
                        image.set_from_surface (surface);
                        return true;
                    }
                } catch (Error e) {
                    // try next candidate
                }
            }
            return false;
        }

        public bool apply_to_image (
            Gtk.Image image,
            string name,
            int pixel_size,
            int scale,
            bool is_fcitx,
            bool prefer_symbolic = true
        ) {
            if (name == "") {
                return false;
            }
            int eff_scale = scale >= 1 ? scale : 1;

            if (is_fcitx && (name == "input-keyboard-symbolic" || name == "input-keyboard")) {
                if (apply_from_theme (custom_theme, image, "fcitx-kbd-symbolic", pixel_size, eff_scale, true)) {
                    return true;
                }
            }

            if (apply_from_theme (custom_theme, image, name, pixel_size, eff_scale, prefer_symbolic)) {
                return true;
            }

            var def_theme = Gtk.IconTheme.get_default ();
            if (def_theme != null) {
                return apply_from_theme (def_theme, image, name, pixel_size, eff_scale, prefer_symbolic);
            }
            return false;
        }
    }

    internal class TraySettings : Object {
        private static TraySettings? instance = null;

        public bool tray_left_click_activate { get; private set; default = true; }
        public bool tray_monochrome_icons { get; private set; default = true; }

        public signal void changed ();

        private FileMonitor? config_dir_monitor = null;
        private string config_file_path = "";

        private TraySettings () {
            string config_dir = Path.build_filename (Environment.get_user_config_dir (), "pantheon-plus");
            config_file_path = Path.build_filename (config_dir, "settings.conf");
            DirUtils.create_with_parents (config_dir, 0755);

            reload ();

            try {
                var dir_file = File.new_for_path (config_dir);
                config_dir_monitor = dir_file.monitor_directory (FileMonitorFlags.WATCH_MOVES, null);
                config_dir_monitor.changed.connect ((file, other_file, event_type) => {
                    bool matches = (file != null && file.get_basename () == "settings.conf") ||
                                   (other_file != null && other_file.get_basename () == "settings.conf");
                    if (matches) {
                        reload ();
                    }
                });
            } catch (Error e) {
                // optional
            }
        }

        public static TraySettings get_default () {
            if (instance == null) {
                instance = new TraySettings ();
            }
            return instance;
        }

        private void reload () {
            bool activate = true;
            bool mono = true;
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
                        if (k == "tray_left_click_activate") {
                            activate = parsed;
                        } else if (k == "tray_monochrome_icons") {
                            mono = parsed;
                        }
                    }
                }
            } catch (Error e) {
                // ignore
            }
            bool diff = (activate != tray_left_click_activate || mono != tray_monochrome_icons);
            tray_left_click_activate = activate;
            tray_monochrome_icons = mono;
            if (diff) {
                changed ();
            }
        }
    }

    private class PixmapData : Object {
        public int32 width;
        public int32 height;
        public uint8[] argb_bytes;

        public PixmapData (int32 width, int32 height, owned uint8[] argb_bytes) {
            this.width = width;
            this.height = height;
            this.argb_bytes = (owned) argb_bytes;
        }
    }

    public class ItemIndicator : Wingpanel.Indicator {
        private const string SNI_INTERFACE = "org.kde.StatusNotifierItem";
        private const string DBUSMENU_INTERFACE = "com.canonical.dbusmenu";
        private const int ICON_PIXEL_SIZE = 16;

        public signal void ready ();
        public signal void vanished ();

        private DBusConnection connection;
        private string bus_name;
        private string object_path;

        private Gtk.EventBox? event_box = null;
        private Gtk.Box? display_box = null;
        private Gtk.Image? icon_image = null;
        private Gtk.Label? ayatana_label = null;
        private DBusMenuView? menu_view = null;

        private uint signal_sub_id = 0;
        private uint refresh_timeout_id = 0;
        private ulong icon_theme_changed_id = 0;
        private ulong tray_settings_changed_id = 0;
        private bool is_registered = false;
        private bool is_ready = false;
        private bool active = false;
        private uint64 generation = 0;
        public bool is_system_im_slot { get; private set; default = false; }
        public int64 cooldown_until { get; private set; default = 0; }

        private string item_id = "";
        private string item_title = "";
        private string item_category = "";
        private string item_status = "Active";
        private string icon_name = "";
        private string attention_icon_name = "";
        private string icon_theme_path = "";
        private string menu_path = "";
        private string x_ayatana_label = "";
        private string tooltip_title = "";
        private string tooltip_body = "";
        private string process_hint = "";
        private bool item_is_menu = false;
        private bool has_item_is_menu_prop = false;

        private Gee.ArrayList<PixmapData> icon_pixmaps;
        private Gee.ArrayList<PixmapData> attention_pixmaps;

        public ItemIndicator (
            DBusConnection connection,
            string bus_name,
            string object_path,
            string code_name,
            bool is_system_im_slot = false
        ) {
            Object (code_name: code_name);
            this.connection = connection;
            this.bus_name = bus_name;
            this.object_path = object_path;
            this.is_system_im_slot = is_system_im_slot;
        }

        internal static bool is_input_method_sni (
            string id,
            string title,
            string icon_name,
            string category
        ) {
            string lid = id.down ();
            string licon = icon_name.down ();
            string ltitle = title.down ();

            if (lid == "fcitx" || lid.contains ("fcitx") || lid.contains ("rime") ||
                lid == "ibus" || lid.has_prefix ("ibus-") || lid.contains ("ibus-ui") ||
                lid.contains ("input-method") || lid.contains ("kimpanel")) {
                return true;
            }
            if (licon.contains ("fcitx") || licon.contains ("rime") || licon.has_prefix ("ibus-")) {
                return true;
            }
            if (category == "SystemServices" &&
                (ltitle.contains ("fcitx") || ltitle.contains ("rime") ||
                 ltitle.contains ("输入法") || ltitle.contains ("键盘 -"))) {
                return true;
            }
            return false;
        }

        construct {
            icon_pixmaps = new Gee.ArrayList<PixmapData> ();
            attention_pixmaps = new Gee.ArrayList<PixmapData> ();
            visible = false;
        }

        public bool registered_in_wingpanel {
            get { return is_registered; }
            set { is_registered = value; }
        }

        public void bind (string new_bus_name, string new_object_path) {
            detach_internal (false);

            generation++;
            bus_name = new_bus_name;
            object_path = new_object_path;
            active = true;
            is_ready = false;

            item_id = "";
            item_title = "";
            item_category = "";
            item_status = "Active";
            icon_name = "";
            attention_icon_name = "";
            icon_theme_path = "";
            menu_path = "";
            x_ayatana_label = "";
            tooltip_title = "";
            tooltip_body = "";
            process_hint = "";
            item_is_menu = false;
            has_item_is_menu_prop = false;
            icon_pixmaps.clear ();
            attention_pixmaps.clear ();

            if (menu_view != null) {
                menu_view.rebind (bus_name);
            }

            signal_sub_id = connection.signal_subscribe (
                bus_name,
                SNI_INTERFACE,
                null,
                object_path,
                null,
                DBusSignalFlags.NONE,
                on_sni_signal
            );

            fetch_process_hint (generation);
            refresh_properties ();
        }

        public void detach () {
            detach_internal (true);
        }

        private void detach_internal (bool hide_indicator) {
            generation++;
            active = false;
            is_ready = false;

            if (refresh_timeout_id != 0) {
                Source.remove (refresh_timeout_id);
                refresh_timeout_id = 0;
            }
            if (signal_sub_id != 0) {
                if (connection != null) {
                    connection.signal_unsubscribe (signal_sub_id);
                }
                signal_sub_id = 0;
            }
            if (menu_view != null) {
                menu_view.teardown ();
            }
            if (hide_indicator) {
                this.close ();
                this.visible = false;
                cooldown_until = get_monotonic_time () + 600000;
            }
        }

        public override void dispose () {
            if (icon_theme_changed_id != 0) {
                SignalHandler.disconnect (UserIconTheme.get_default (), icon_theme_changed_id);
                icon_theme_changed_id = 0;
            }
            if (tray_settings_changed_id != 0) {
                SignalHandler.disconnect (TraySettings.get_default (), tray_settings_changed_id);
                tray_settings_changed_id = 0;
            }
            detach_internal (false);
            base.dispose ();
        }

        public override Gtk.Widget get_display_widget () {
            if (event_box == null) {
                event_box = new Gtk.EventBox ();
                event_box.visible_window = false;
                event_box.above_child = true;
                event_box.add_events (
                    Gdk.EventMask.BUTTON_PRESS_MASK |
                    Gdk.EventMask.SCROLL_MASK |
                    Gdk.EventMask.SMOOTH_SCROLL_MASK
                );

                display_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
                    valign = Gtk.Align.CENTER,
                    halign = Gtk.Align.CENTER
                };
                display_box.get_style_context ().add_class ("tray-item");
                if (is_system_im_slot) {
                    display_box.get_style_context ().add_class ("tray-system-im");
                }

                icon_image = new Gtk.Image () {
                    pixel_size = ICON_PIXEL_SIZE,
                    valign = Gtk.Align.CENTER,
                    halign = Gtk.Align.CENTER
                };
                icon_image.style_updated.connect (() => {
                    update_icon ();
                });
                icon_image.notify["scale-factor"].connect (() => {
                    update_icon ();
                });
                if (icon_theme_changed_id == 0) {
                    icon_theme_changed_id = UserIconTheme.get_default ().changed.connect (() => {
                        update_icon ();
                    });
                }
                if (tray_settings_changed_id == 0) {
                    tray_settings_changed_id = TraySettings.get_default ().changed.connect (() => {
                        update_icon ();
                    });
                }

                display_box.pack_start (icon_image, false, false, 0);

                ayatana_label = new Gtk.Label ("") {
                    valign = Gtk.Align.CENTER,
                    no_show_all = true,
                    visible = false
                };
                display_box.pack_start (ayatana_label, false, false, 0);

                event_box.add (display_box);
                setup_input_handlers (event_box);
                event_box.show_all ();
                apply_ui_state ();
            }

            return event_box;
        }

        public override Gtk.Widget? get_widget () {
            if (menu_view == null) {
                menu_view = new DBusMenuView (connection, bus_name);
                menu_view.request_close.connect (() => {
                    this.close ();
                });
                menu_view.request_activate.connect (() => {
                    call_activate (false);
                });
                menu_view.set_fallback_title (get_display_name ());
                if (menu_path != "") {
                    menu_view.set_menu_path (menu_path);
                }
            }
            return menu_view;
        }

        public override void opened () {
            if (menu_view != null) {
                menu_view.on_opened ();
            }
        }

        public override void closed () {
            if (menu_view != null) {
                menu_view.on_closed ();
            }
        }

        private void setup_input_handlers (Gtk.EventBox target) {
            TraySettings.get_default ();

            target.button_press_event.connect ((ev) => {
                if (ev.button == Gdk.BUTTON_PRIMARY) {
                    bool direct_activate = TraySettings.get_default ().tray_left_click_activate;
                    if (!direct_activate || is_pure_menu_indicator ()) {
                        if (!item_is_menu) {
                            call_activate (true);
                            return true;
                        }
                        return false;
                    }
                    if (!item_is_menu && has_item_is_menu_prop && !is_ayatana_appindicator ()) {
                        call_activate_with_smart_fallback ();
                    } else {
                        wake_via_dbusmenu_then_activate_or_popover ();
                    }
                    return true;
                } else if (ev.button == Gdk.BUTTON_SECONDARY) {
                    if (has_dbusmenu ()) {
                        // Let Wingpanel open its native popover via toggle action
                        toggle_wingpanel_popover ();
                    } else {
                        call_context_menu ();
                    }
                    return true;
                } else if (ev.button == Gdk.BUTTON_MIDDLE) {
                    call_secondary_activate ();
                    return true;
                }
                return false;
            });

            target.scroll_event.connect ((ev) => {
                if (ev.direction == Gdk.ScrollDirection.UP) {
                    call_scroll (-120, "vertical");
                    return true;
                } else if (ev.direction == Gdk.ScrollDirection.DOWN) {
                    call_scroll (120, "vertical");
                    return true;
                } else if (ev.direction == Gdk.ScrollDirection.SMOOTH) {
                    if (ev.delta_y.abs () > 0.01) {
                        call_scroll ((int32) Math.round (ev.delta_y * 120.0), "vertical");
                        return true;
                    }
                }
                return false;
            });
        }

        private void fetch_process_hint (uint64 gen) {
            if (!active || bus_name == "") {
                return;
            }
            connection.call.begin (
                "org.freedesktop.DBus",
                "/org/freedesktop/DBus",
                "org.freedesktop.DBus",
                "GetConnectionUnixProcessID",
                new Variant ("(s)", bus_name),
                new VariantType ("(u)"),
                DBusCallFlags.NONE,
                1500,
                null,
                (obj, res) => {
                    if (!active || gen != generation) {
                        return;
                    }
                    try {
                        var reply = connection.call.end (res);
                        uint32 pid = reply.get_child_value (0).get_uint32 ();
                        if (pid == 0) {
                            return;
                        }
                        var sb = new StringBuilder ();
                        string comm = "";
                        if (FileUtils.get_contents ("/proc/%u/comm".printf (pid), out comm)) {
                            sb.append (comm.strip ().down ());
                        }
                        try {
                            string exe = FileUtils.read_link ("/proc/%u/exe".printf (pid));
                            if (exe != "") {
                                if (sb.len > 0) {
                                    sb.append_c (' ');
                                }
                                sb.append (exe.down ());
                            }
                        } catch (FileError fe) {
                            // optional
                        }
                        string hint = sb.str.strip ();
                        if (hint != "" && hint != process_hint) {
                            process_hint = hint;
                            update_icon ();
                        }
                    } catch (Error e) {
                        // optional
                    }
                }
            );
        }

        private bool has_dbusmenu () {
            return menu_path != "" && menu_path != "/";
        }

        private bool is_ayatana_appindicator () {
            return object_path.contains ("/org/ayatana/NotificationItem/") ||
                   object_path.contains ("/org/ayatana/AppIndicator/");
        }

        private bool is_pure_menu_indicator () {
            string lid = item_id.down ();
            if (lid == "fcitx" || lid.contains ("fcitx") || lid.contains ("ibus") ||
                lid.contains ("rime") || lid.contains ("nm-applet") ||
                lid.contains ("networkmanager") || lid.contains ("blueman")) {
                return true;
            }
            if (item_is_menu && (item_category == "SystemServices" || item_category == "Hardware")) {
                return true;
            }
            return false;
        }

        private void toggle_wingpanel_popover () {
            unowned var app = GLib.Application.get_default ();
            if (app != null) {
                app.activate_action ("toggle-indicator", new Variant.string (code_name));
            }
        }

        private void call_activate_with_smart_fallback () {
            if (!active) {
                return;
            }
            uint64 gen = generation;
            connection.call.begin (
                bus_name,
                object_path,
                SNI_INTERFACE,
                "Activate",
                new Variant ("(ii)", 0, 0),
                null,
                DBusCallFlags.NONE,
                3000,
                null,
                (obj, res) => {
                    try {
                        connection.call.end (res);
                    } catch (Error e) {
                        if (active && gen == generation && has_dbusmenu ()) {
                            wake_via_dbusmenu_async.begin (gen, false);
                        }
                    }
                }
            );
        }

        private void wake_via_dbusmenu_then_activate_or_popover () {
            if (!active) {
                return;
            }
            uint64 gen = generation;
            if (has_dbusmenu ()) {
                wake_via_dbusmenu_async.begin (gen, true);
            } else {
                call_activate (true);
            }
        }

        private async void wake_via_dbusmenu_async (uint64 gen, bool fallback_to_activate) {
            if (!active || gen != generation || !has_dbusmenu ()) {
                return;
            }
            try {
                yield connection.call (
                    bus_name,
                    menu_path,
                    DBUSMENU_INTERFACE,
                    "AboutToShow",
                    new Variant ("(i)", 0),
                    new VariantType ("(b)"),
                    DBusCallFlags.NONE,
                    800,
                    null
                );
            } catch (Error e) {}

            if (!active || gen != generation) {
                return;
            }

            try {
                var args = new Variant.tuple ({
                    new Variant.int32 (0),
                    new Variant.int32 (2),
                    new Variant.strv ({ "label", "enabled", "visible", "type" })
                });
                var reply = yield connection.call (
                    bus_name,
                    menu_path,
                    DBUSMENU_INTERFACE,
                    "GetLayout",
                    args,
                    new VariantType ("(u(ia{sv}av))"),
                    DBusCallFlags.NONE,
                    2500,
                    null
                );
                if (!active || gen != generation) {
                    return;
                }
                int32 target_id = -1;
                int best_prio = 0;
                scan_wake_menu (reply.get_child_value (1), 0, ref target_id, ref best_prio);
                if (target_id >= 0) {
                    uint32 ts = (uint32) ((get_monotonic_time () / 1000) & 0xFFFFFFFF);
                    var ev = new Variant.tuple ({
                        new Variant.int32 (target_id),
                        new Variant.string ("clicked"),
                        new Variant.variant (new Variant.int32 (0)),
                        new Variant.uint32 (ts)
                    });
                    yield connection.call (
                        bus_name,
                        menu_path,
                        DBUSMENU_INTERFACE,
                        "Event",
                        ev,
                        null,
                        DBusCallFlags.NONE,
                        2500,
                        null
                    );
                    return;
                }
            } catch (Error e) {}

            if (!active || gen != generation) {
                return;
            }
            if (fallback_to_activate) {
                call_activate (true);
            } else {
                toggle_wingpanel_popover ();
            }
        }

        private static void scan_wake_menu (Variant v, int depth, ref int32 best_id, ref int best_prio) {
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
                    if (k == null || val == null) continue;
                    if (k == "label" && val.is_of_type (VariantType.STRING)) label = val.get_string ().replace ("_", "").strip ().down ();
                    else if (k == "type" && val.is_of_type (VariantType.STRING)) item_type = val.get_string ();
                    else if (k == "enabled" && val.is_of_type (VariantType.BOOLEAN)) enabled = val.get_boolean ();
                    else if (k == "visible" && val.is_of_type (VariantType.BOOLEAN)) visible = val.get_boolean ();
                }
                if (enabled && visible && item_type != "separator" && label != "") {
                    string[] bads = { "quit", "exit", "logout", "close", "setting", "preference", "退出", "关闭", "设置", "注销" };
                    bool blocked = false;
                    foreach (var b in bads) {
                        if (label.contains (b)) { blocked = true; break; }
                    }
                    if (!blocked) {
                        int prio = 0;
                        if (label == "show" || label == "open" || label == "显示" || label == "打开" || label == "主界面" || label == "主窗口") {
                            prio = 100;
                        } else if (label.contains ("show") || label.contains ("open") || label.contains ("显示") || label.contains ("打开") || label.contains ("主窗口") || label.contains ("主界面")) {
                            prio = 90;
                        }
                        if (prio > best_prio) {
                            best_prio = prio;
                            best_id = id;
                        }
                    }
                }
            }

            if (depth < 2 && children_v.is_container ()) {
                var citer = children_v.iterator ();
                Variant? child = null;
                while ((child = citer.next_value ()) != null) {
                    scan_wake_menu (child, depth + 1, ref best_id, ref best_prio);
                }
            }
        }

        private void call_activate (bool fallback_to_menu) {
            if (!active) return;
            uint64 gen = generation;
            connection.call.begin (
                bus_name, object_path, SNI_INTERFACE, "Activate",
                new Variant ("(ii)", 0, 0), null, DBusCallFlags.NONE, 3000, null,
                (obj, res) => {
                    try {
                        connection.call.end (res);
                    } catch (Error e) {
                        if (fallback_to_menu && has_dbusmenu () && active && gen == generation) {
                            toggle_wingpanel_popover ();
                        }
                    }
                }
            );
        }

        private void call_secondary_activate () {
            if (!active) return;
            connection.call.begin (
                bus_name, object_path, SNI_INTERFACE, "SecondaryActivate",
                new Variant ("(ii)", 0, 0), null, DBusCallFlags.NONE, 3000, null,
                (obj, res) => { try { connection.call.end (res); } catch (Error e) {} }
            );
        }

        private void call_context_menu () {
            if (!active) return;
            uint64 gen = generation;
            connection.call.begin (
                bus_name, object_path, SNI_INTERFACE, "ContextMenu",
                new Variant ("(ii)", 0, 0), null, DBusCallFlags.NONE, 3000, null,
                (obj, res) => {
                    try {
                        connection.call.end (res);
                    } catch (Error e) {
                        if (has_dbusmenu () && active && gen == generation) {
                            toggle_wingpanel_popover ();
                        }
                    }
                }
            );
        }

        private void call_scroll (int32 delta, string orientation) {
            if (!active) return;
            connection.call.begin (
                bus_name, object_path, SNI_INTERFACE, "Scroll",
                new Variant ("(is)", delta, orientation), null, DBusCallFlags.NONE, 2000, null,
                (obj, res) => { try { connection.call.end (res); } catch (Error e) {} }
            );
        }

        private void on_sni_signal (
            DBusConnection conn,
            string? sender_name,
            string obj_path,
            string iface_name,
            string sig_name,
            Variant parameters
        ) {
            if (!active) return;
            switch (sig_name) {
                case "NewStatus":
                    if (parameters.n_children () >= 1 && parameters.get_child_value (0).is_of_type (VariantType.STRING)) {
                        item_status = parameters.get_child_value (0).get_string ();
                        apply_ui_state ();
                    }
                    schedule_refresh ();
                    break;
                case "NewIconThemePath":
                    if (parameters.n_children () >= 1 && parameters.get_child_value (0).is_of_type (VariantType.STRING)) {
                        icon_theme_path = parameters.get_child_value (0).get_string ();
                    }
                    schedule_refresh ();
                    break;
                case "XAyatanaNewLabel":
                    if (parameters.n_children () >= 1 && parameters.get_child_value (0).is_of_type (VariantType.STRING)) {
                        x_ayatana_label = parameters.get_child_value (0).get_string ();
                        apply_ui_state ();
                    }
                    break;
                case "NewIcon":
                case "NewAttentionIcon":
                case "NewOverlayIcon":
                case "NewTitle":
                case "NewToolTip":
                    schedule_refresh ();
                    break;
            }
        }

        private void schedule_refresh () {
            if (!active || refresh_timeout_id != 0) return;
            refresh_timeout_id = Timeout.add (30, () => {
                refresh_timeout_id = 0;
                refresh_properties ();
                return Source.REMOVE;
            });
        }

        public void refresh_properties () {
            if (!active) return;
            uint64 gen = generation;

            connection.call.begin (
                bus_name,
                object_path,
                "org.freedesktop.DBus.Properties",
                "GetAll",
                new Variant ("(s)", SNI_INTERFACE),
                new VariantType ("(a{sv})"),
                DBusCallFlags.NONE,
                3000,
                null,
                (obj, res) => {
                    if (!active || gen != generation) return;
                    try {
                        var reply = connection.call.end (res);
                        parse_properties_dict (reply.get_child_value (0));
                        finish_refresh ();
                    } catch (Error e) {
                        if (e is DBusError.SERVICE_UNKNOWN || e is DBusError.NAME_HAS_NO_OWNER || e is DBusError.UNKNOWN_OBJECT) {
                            vanished ();
                            return;
                        }
                        fetch_properties_individually (gen);
                    }
                }
            );
        }

        private void fetch_properties_individually (uint64 gen) {
            string[] prop_names = {
                "Id", "Title", "Category", "Status", "IconName", "IconPixmap",
                "AttentionIconName", "AttentionIconPixmap",
                "IconThemePath", "Menu", "ItemIsMenu", "ToolTip", "XAyatanaLabel"
            };
            int remaining = prop_names.length;
            foreach (var prop in prop_names) {
                string prop_copy = prop;
                connection.call.begin (
                    bus_name, object_path, "org.freedesktop.DBus.Properties", "Get",
                    new Variant ("(ss)", SNI_INTERFACE, prop_copy),
                    new VariantType ("(v)"), DBusCallFlags.NONE, 2000, null,
                    (obj, res) => {
                        if (!active || gen != generation) return;
                        try {
                            var reply = connection.call.end (res);
                            apply_single_property (prop_copy, reply.get_child_value (0).get_variant ());
                        } catch (Error e) {}
                        remaining--;
                        if (remaining == 0) {
                            finish_refresh ();
                        }
                    }
                );
            }
        }

        private void parse_properties_dict (Variant dict) {
            var iter = dict.iterator ();
            string? key = null;
            Variant? val = null;
            while (iter.next ("{sv}", &key, &val)) {
                if (key != null && val != null) {
                    apply_single_property (key, val);
                }
            }
        }

        private void apply_single_property (string key, Variant val) {
            switch (key) {
                case "Id":
                    if (val.is_of_type (VariantType.STRING)) item_id = val.get_string ();
                    break;
                case "Title":
                    if (val.is_of_type (VariantType.STRING)) item_title = val.get_string ();
                    break;
                case "Category":
                    if (val.is_of_type (VariantType.STRING)) item_category = val.get_string ();
                    break;
                case "Status":
                    if (val.is_of_type (VariantType.STRING)) item_status = val.get_string ();
                    break;
                case "IconName":
                    if (val.is_of_type (VariantType.STRING)) icon_name = val.get_string ();
                    break;
                case "AttentionIconName":
                    if (val.is_of_type (VariantType.STRING)) attention_icon_name = val.get_string ();
                    break;
                case "IconThemePath":
                    if (val.is_of_type (VariantType.STRING)) icon_theme_path = val.get_string ();
                    break;
                case "ItemIsMenu":
                    if (val.is_of_type (VariantType.BOOLEAN)) {
                        item_is_menu = val.get_boolean ();
                        has_item_is_menu_prop = true;
                    }
                    break;
                case "Menu":
                    if (val.is_of_type (VariantType.OBJECT_PATH) || val.is_of_type (VariantType.STRING)) {
                        menu_path = val.get_string ();
                    }
                    break;
                case "XAyatanaLabel":
                    if (val.is_of_type (VariantType.STRING)) x_ayatana_label = val.get_string ();
                    break;
                case "IconPixmap":
                    parse_pixmap_array (val, icon_pixmaps);
                    break;
                case "AttentionIconPixmap":
                    parse_pixmap_array (val, attention_pixmaps);
                    break;
                case "ToolTip":
                    parse_tooltip (val);
                    break;
            }
        }

        private static void parse_pixmap_array (Variant val, Gee.ArrayList<PixmapData> target) {
            target.clear ();
            if (!val.is_container ()) return;
            var iter = val.iterator ();
            Variant? elem = null;
            while ((elem = iter.next_value ()) != null) {
                if (!elem.is_container () || elem.n_children () < 3) continue;
                var w_v = elem.get_child_value (0);
                var h_v = elem.get_child_value (1);
                var bytes_v = elem.get_child_value (2);
                if (!w_v.is_of_type (VariantType.INT32) || !h_v.is_of_type (VariantType.INT32)) continue;
                int32 w = w_v.get_int32 ();
                int32 h = h_v.get_int32 ();
                size_t expected = (size_t) w * (size_t) h * 4;
                if (w <= 0 || h <= 0 || w > 1024 || h > 1024) continue;
                if (bytes_v.get_size () < expected) continue;
                unowned uint8[] raw = (uint8[]) bytes_v.get_data ();
                uint8[] copy = new uint8[expected];
                Memory.copy (copy, raw, expected);
                target.add (new PixmapData (w, h, (owned) copy));
            }
        }

        private void parse_tooltip (Variant val) {
            tooltip_title = "";
            tooltip_body = "";
            if (val.is_of_type (VariantType.STRING)) {
                tooltip_title = val.get_string ().strip ();
                return;
            }
            if (val.is_container () && val.n_children () >= 4) {
                var t_v = val.get_child_value (2);
                var d_v = val.get_child_value (3);
                if (t_v.is_of_type (VariantType.STRING)) tooltip_title = t_v.get_string ().strip ();
                if (d_v.is_of_type (VariantType.STRING)) tooltip_body = d_v.get_string ().strip ();
            }
        }

        private void finish_refresh () {
            if (!active) return;
            apply_ui_state ();
            if (menu_view != null) {
                menu_view.set_fallback_title (get_display_name ());
                menu_view.set_menu_path (menu_path);
            }
            bool should_show = (item_status != "Passive");
            if (!is_ready) {
                is_ready = true;
                visible = should_show;
                ready ();
            } else {
                if (!should_show && visible) {
                    this.close ();
                }
                visible = should_show;
            }
        }

        private void apply_ui_state () {
            if (active && is_ready) {
                bool should_show = (item_status != "Passive");
                if (!should_show && visible) {
                    this.close ();
                }
                visible = should_show;
            }
            if (display_box == null || icon_image == null) {
                return;
            }

            update_icon ();

            string tip = tooltip_title != "" ? tooltip_title : (item_title != "" ? item_title : item_id);
            if (event_box != null) {
                event_box.tooltip_text = tip != "" ? tip : null;
            }

            if (ayatana_label != null) {
                string trimmed = x_ayatana_label.strip ();
                ayatana_label.label = trimmed;
                ayatana_label.visible = trimmed != "";
            }
        }

        private string get_display_name () {
            if (item_title != "") return item_title;
            if (tooltip_title != "") return tooltip_title;
            if (item_id != "") return item_id;
            return bus_name;
        }

        private static bool matches_token (string text, string token) {
            if (text == "" || token == "") return false;
            if (text == token) return true;
            int idx = 0;
            int tlen = token.length;
            int len = text.length;
            while (idx <= len - tlen) {
                int pos = text.index_of (token, idx);
                if (pos < 0) return false;
                bool left_ok = (pos == 0) || !text[pos - 1].isalnum ();
                int end = pos + tlen;
                bool right_ok = (end == len) || !text[end].isalnum ();
                if (left_ok && right_ok) return true;
                idx = pos + 1;
            }
            return false;
        }

        private string? resolve_symbolic_tray_override () {
            string lid = item_id.down ();
            string ltitle = item_title.down ();
            string ltip = tooltip_title.down ();
            string licon = icon_name.down ();
            string lpath = object_path.down ();
            string lproc = process_hint;

            if (lid.contains ("antigravity") || ltitle.contains ("antigravity") ||
                ltip.contains ("antigravity") || licon.contains ("antigravity") ||
                lpath.contains ("antigravity") || lproc.contains ("antigravity") ||
                ltitle.contains ("反重力") || ltip.contains ("反重力")) {
                return "antigravity-tray-symbolic";
            }
            if (lid.contains ("feishu") || ltitle.contains ("feishu") ||
                ltip.contains ("feishu") || licon.contains ("feishu") ||
                lpath.contains ("feishu") || lproc.contains ("feishu") ||
                ltitle.contains ("飞书") || ltip.contains ("飞书") ||
                lid.contains ("larksuite") || lproc.contains ("bytedance/lark") ||
                matches_token (lid, "lark") || matches_token (ltitle, "lark") ||
                matches_token (ltip, "lark") || matches_token (licon, "lark")) {
                return "feishu-tray-symbolic";
            }
            if (lid.contains ("corplink") || ltitle.contains ("corplink") ||
                ltip.contains ("corplink") || licon.contains ("corplink") ||
                lpath.contains ("corplink") || lproc.contains ("corplink") ||
                lid.contains ("feilian") || lproc.contains ("feilian") ||
                ltitle.contains ("飞连") || ltip.contains ("飞连")) {
                return "corplink-tray-symbolic";
            }
            if (lid.contains ("sunlogin") || ltitle.contains ("sunlogin") ||
                ltip.contains ("sunlogin") || licon.contains ("sunlogin") ||
                lpath.contains ("sunlogin") || lproc.contains ("sunlogin") ||
                lid.contains ("awesun") || ltitle.contains ("awesun") ||
                lproc.contains ("awesun") || ltitle.contains ("向日葵") || ltip.contains ("向日葵")) {
                return "sunlogin-tray-symbolic";
            }
            if (lid.contains ("uuyc") || ltitle.contains ("uuyc") ||
                ltip.contains ("uuyc") || licon.contains ("uuyc") ||
                lpath.contains ("uuyc") || lproc.contains ("uuyc") ||
                ltitle.contains ("网易uu") || ltip.contains ("网易uu") ||
                ltitle.contains ("uu远程") || ltip.contains ("uu远程")) {
                return "uuyc-tray-symbolic";
            }
            if (lid.contains ("wechat") || lid.contains ("weixin") ||
                ltitle.contains ("wechat") || ltitle.contains ("weixin") ||
                lproc.contains ("wechat") || ltitle.contains ("微信")) {
                return "wechat-tray-symbolic";
            }
            if (lid.contains ("linuxqq") || lid.contains ("tencent-qq") || lid.contains ("com.qq.qq") ||
                lproc.contains ("linuxqq") || lproc.contains ("/qq/qq") ||
                matches_token (lid, "qq") || matches_token (ltitle, "qq")) {
                return "qq-tray-symbolic";
            }
            if (lid.contains ("discord") || lproc.contains ("discord") || lid.contains ("vesktop") || lproc.contains ("vesktop")) {
                bool unread = (item_status == "NeedsAttention") || licon.contains ("unread") || licon.contains ("badge");
                return unread ? "discord-tray-unread-symbolic" : "discord-tray-symbolic";
            }
            if (matches_token (lid, "steam") || matches_token (lproc, "steam") || lproc.contains ("steamwebhelper")) {
                return "steam-tray-symbolic";
            }
            if (lid.contains ("lutris") || lproc.contains ("lutris")) {
                return "lutris-tray-symbolic";
            }
            if (lid.contains ("oopz") || lproc.contains ("oopz")) {
                return "oopz-tray-symbolic";
            }
            if (lid.contains ("sunshine") || lproc.contains ("sunshine") ||
                lid.contains ("zenith") || lproc.contains ("zenith")) {
                return "sunshine-tray-symbolic";
            }
            if (lid.contains ("pantheon-caffeine") || matches_token (lid, "caffeine") || lproc.contains ("pantheon-caffeine")) {
                return "pantheon-caffeine-symbolic";
            }
            if (lid.contains ("clash") || lproc.contains ("clash") || lid.contains ("mihomo") || lproc.contains ("mihomo")) {
                return "clash-tray-symbolic";
            }
            if (lid.contains ("telegram") || lproc.contains ("telegram")) {
                return "telegram-tray-symbolic";
            }
            if (lid.contains ("flameshot") || lproc.contains ("flameshot")) {
                return "flameshot-tray-symbolic";
            }
            return null;
        }

        private void update_icon () {
            if (icon_image == null) {
                return;
            }
            int scale = icon_image.get_scale_factor ();
            if (scale < 1) {
                scale = 1;
            }
            int target_px = ICON_PIXEL_SIZE * scale;

            string? sym_override = resolve_symbolic_tray_override ();
            if (sym_override != null) {
                if (UserIconTheme.get_default ().apply_to_image (icon_image, sym_override, ICON_PIXEL_SIZE, scale, false, true)) {
                    if (display_box != null) {
                        display_box.get_style_context ().add_class ("tray-symbolic");
                    }
                    return;
                }
            }

            if (item_status == "NeedsAttention") {
                if (try_apply_icon (attention_icon_name, attention_pixmaps, target_px, scale)) {
                    return;
                }
            }

            if (try_apply_icon (icon_name, icon_pixmaps, target_px, scale)) {
                return;
            }

            UserIconTheme.get_default ().apply_to_image (icon_image, "application-x-executable-symbolic", ICON_PIXEL_SIZE, scale, false, true);
        }

        private bool try_apply_icon (
            string name,
            Gee.ArrayList<PixmapData> pixmaps,
            int target_px,
            int scale
        ) {
            bool mono = TraySettings.get_default ().tray_monochrome_icons;
            bool is_fcitx = (item_id == "Fcitx" || item_id.ascii_down ().has_prefix ("fcitx"));

            if (name != "" && !name.has_prefix ("/")) {
                if (UserIconTheme.get_default ().apply_to_image (icon_image, name, ICON_PIXEL_SIZE, scale, is_fcitx, true)) {
                    return true;
                }
            }

            Gdk.Pixbuf? raw_pb = null;

            if (name.has_prefix ("/") && FileUtils.test (name, FileTest.IS_REGULAR)) {
                try {
                    raw_pb = new Gdk.Pixbuf.from_file_at_scale (name, target_px, target_px, true);
                } catch (Error e) {}
            }

            if (raw_pb == null && name != "" && icon_theme_path != "" && FileUtils.test (icon_theme_path, FileTest.IS_DIR)) {
                string[] exts = { "", ".svg", ".png", ".xpm", ".ico" };
                foreach (var ext in exts) {
                    string cand = Path.build_filename (icon_theme_path, name + ext);
                    if (FileUtils.test (cand, FileTest.IS_REGULAR)) {
                        try {
                            raw_pb = new Gdk.Pixbuf.from_file_at_scale (cand, target_px, target_px, true);
                            break;
                        } catch (Error e) {}
                    }
                }
            }

            if (raw_pb == null && pixmaps.size > 0) {
                raw_pb = pixbuf_from_pixmaps (pixmaps, target_px);
            }

            if (raw_pb != null) {
                Gdk.Pixbuf final_pb = mono ? monochromize_pixbuf (raw_pb) : raw_pb;
                var surface = Gdk.cairo_surface_create_from_pixbuf (final_pb, scale, icon_image.get_window ());
                icon_image.set_from_surface (surface);
                return true;
            }

            return false;
        }

        private Gdk.Pixbuf monochromize_pixbuf (Gdk.Pixbuf src) {
            Gdk.RGBA fg = icon_image.get_style_context ().get_color (Gtk.StateFlags.NORMAL);
            uint8 fr = (uint8) (fg.red.clamp (0.0, 1.0) * 255.0);
            uint8 fg_c = (uint8) (fg.green.clamp (0.0, 1.0) * 255.0);
            uint8 fb = (uint8) (fg.blue.clamp (0.0, 1.0) * 255.0);

            var rgba = src.has_alpha ? src.copy () : src.add_alpha (false, 0, 0, 0);
            int w = rgba.width;
            int h = rgba.height;
            int rs = rgba.rowstride;
            int nc = rgba.n_channels;
            unowned uint8[] pixels = rgba.get_pixels ();

            for (int y = 0; y < h; y++) {
                int row = y * rs;
                for (int x = 0; x < w; x++) {
                    int off = row + x * nc;
                    uint8 a = pixels[off + 3];
                    if (a == 0) {
                        continue;
                    }
                    pixels[off + 0] = fr;
                    pixels[off + 1] = fg_c;
                    pixels[off + 2] = fb;
                }
            }
            return rgba;
        }

        private static Gdk.Pixbuf? pixbuf_from_pixmaps (Gee.ArrayList<PixmapData> pixmaps, int target_px) {
            PixmapData? best = null;
            foreach (var pm in pixmaps) {
                if (best == null) {
                    best = pm;
                    continue;
                }
                bool best_ok = best.width >= target_px;
                bool pm_ok = pm.width >= target_px;
                if (pm_ok && !best_ok) best = pm;
                else if (pm_ok && best_ok && pm.width < best.width) best = pm;
                else if (!pm_ok && !best_ok && pm.width > best.width) best = pm;
            }
            if (best == null || best.width <= 0 || best.height <= 0) {
                return null;
            }

            size_t count = (size_t) best.width * (size_t) best.height;
            uint8[] rgba = new uint8[count * 4];
            for (size_t i = 0; i < count; i++) {
                size_t off = i * 4;
                rgba[off + 0] = best.argb_bytes[off + 1];
                rgba[off + 1] = best.argb_bytes[off + 2];
                rgba[off + 2] = best.argb_bytes[off + 3];
                rgba[off + 3] = best.argb_bytes[off + 0];
            }

            var pb = new Gdk.Pixbuf.with_unowned_data (
                rgba,
                Gdk.Colorspace.RGB,
                true,
                8,
                best.width,
                best.height,
                best.width * 4,
                null
            ).copy ();

            if (pb.width != target_px || pb.height != target_px) {
                return pb.scale_simple (target_px, target_px, Gdk.InterpType.BILINEAR);
            }
            return pb;
        }
    }
}
