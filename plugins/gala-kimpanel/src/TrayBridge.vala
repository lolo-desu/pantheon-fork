/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Lightweight StatusNotifierItem (/StatusNotifierItem) + com.canonical.dbusmenu
 * (/MenuBar) bridge for Fcitx5 kimpanel properties.
 *
 * Because Fcitx5 suspends ClassicUI (and its built-in notificationitem tray)
 * whenever kimpanel is active, this bridge preserves the native Pantheon
 * wingpanel-tray Fcitx5/Rime symbolic indicator and popover menu seamlessly.
 */

namespace GalaKimpanel {

    public struct KimProperty {
        public string key;
        public string label;
        public string icon;
        public string tip;
        public string hint;

        public static KimProperty? parse (string raw) {
            string[] parts = raw.split (":", 5);
            if (parts.length < 4) {
                return null;
            }
            var p = KimProperty ();
            p.key = parts[0];
            p.label = parts[1];
            p.icon = parts[2];
            p.tip = parts[3];
            p.hint = parts.length >= 5 ? parts[4] : "";
            return p;
        }
    }

    public struct SniPixmap {
        public int width;
        public int height;
        public uint8[] data;
    }

    public struct SniToolTip {
        public string icon_name;
        public SniPixmap[] icon_pixmap;
        public string title;
        public string description;
    }

    [DBus (name = "org.kde.StatusNotifierItem")]
    public class SniExportObject : GLib.Object {
        public string category { get { return "SystemServices"; } }
        public string id { get { return "Fcitx"; } }
        public string title { get; set; default = "Fcitx"; }
        public string status { get; set; default = "Active"; }
        public string icon_name { get; set; default = "input-keyboard-symbolic"; }
        public string icon_theme_path { get { return ""; } }
        public bool item_is_menu { get { return false; } }
        public ObjectPath menu { owned get { return new ObjectPath ("/MenuBar"); } }

        public SniToolTip tool_tip {
            owned get {
                return SniToolTip () {
                    icon_name = icon_name,
                    icon_pixmap = {},
                    title = title,
                    description = tip_description
                };
            }
        }

        [DBus (visible = false)]
        public string tip_description { get; set; default = ""; }

        [DBus (visible = false)]
        public signal void activated ();

        public signal void new_title ();
        public signal void new_icon ();
        public signal void new_tool_tip ();
        public signal void new_status (string status);

        public void activate (int x, int y) throws DBusError, IOError {
            activated ();
        }

        public void secondary_activate (int x, int y) throws DBusError, IOError {
        }

        public void context_menu (int x, int y) throws DBusError, IOError {
        }

        public void scroll (int delta, string orientation) throws DBusError, IOError {
        }
    }

    public struct MenuLayoutItem {
        public int id;
        public HashTable<string, Variant> properties;
        public Variant[] children;
    }

    public struct MenuGroupProperty {
        public int id;
        public HashTable<string, Variant> properties;
    }

    [DBus (name = "com.canonical.dbusmenu")]
    public class DBusMenuExportObject : GLib.Object {
        public uint32 version { get { return 3; } }
        public string status { get { return "normal"; } }

        public signal void layout_updated (uint32 revision, int parent);

        [DBus (visible = false)]
        public signal void item_clicked (int id);

        [DBus (visible = false)]
        public uint32 revision = 1;

        [DBus (visible = false)]
        public string current_title = "Fcitx";

        [DBus (visible = false)]
        public string current_icon = "input-keyboard-symbolic";

        [DBus (visible = false)]
        public string current_tip = "";

        [DBus (visible = false)]
        public GenericArray<KimProperty?> props = new GenericArray<KimProperty?> ();

        public const int ID_TOGGLE = 1001;
        public const int ID_SEP_ACTIONS = 1002;
        public const int ID_SEP_SYSTEM = 1003;
        public const int ID_CONFIGURE = 1004;
        public const int ID_RESTART = 1005;
        public const int ID_EXIT = 1006;
        public const int ID_PROP_BASE = 2000;

        private Variant make_item_variant (int id, string label, string icon_name, bool is_separator = false) {
            var props_b = new VariantBuilder (new VariantType ("a{sv}"));
            if (is_separator) {
                props_b.add ("{sv}", "type", new Variant.string ("separator"));
            } else {
                props_b.add ("{sv}", "label", new Variant.string (label));
                props_b.add ("{sv}", "enabled", new Variant.boolean (true));
                props_b.add ("{sv}", "visible", new Variant.boolean (true));
                if (icon_name.length > 0) {
                    props_b.add ("{sv}", "icon-name", new Variant.string (icon_name));
                }
            }
            var children_b = new VariantBuilder (new VariantType ("av"));
            return new Variant ("(ia{sv}av)", id, props_b, children_b);
        }

        public void get_layout (
            int parent_id,
            int recursion_depth,
            string[] property_names,
            out uint32 out_revision,
            out MenuLayoutItem layout
        ) throws DBusError, IOError {
            out_revision = revision;

            var root_props = new HashTable<string, Variant> (str_hash, str_equal);
            root_props.insert ("children-display", new Variant.string ("submenu"));

            var children_list = new GenericArray<Variant> ();
            string toggle_label = current_tip.length > 0
                ? "%s (%s)".printf (current_title, current_tip)
                : current_title;
            children_list.add (make_item_variant (ID_TOGGLE, toggle_label, current_icon));

            if (props.length > 0) {
                children_list.add (make_item_variant (ID_SEP_ACTIONS, "", "", true));
                for (int i = 0; i < props.length; i++) {
                    unowned KimProperty? p = props[i];
                    if (p == null) {
                        continue;
                    }
                    string text = p.label.length > 0 ? p.label : p.tip;
                    if (text.length == 0) {
                        continue;
                    }
                    children_list.add (make_item_variant (ID_PROP_BASE + i, text, p.icon));
                }
            }

            children_list.add (make_item_variant (ID_SEP_SYSTEM, "", "", true));
            bool zh = is_zh_locale ();
            children_list.add (make_item_variant (ID_CONFIGURE, zh ? "配置输入法" : "Configure Input Method", "preferences-system-symbolic"));
            children_list.add (make_item_variant (ID_RESTART, zh ? "重新加载配置" : "Reload Configuration", "view-refresh-symbolic"));
            children_list.add (make_item_variant (ID_EXIT, zh ? "退出" : "Quit", "application-exit-symbolic"));

            Variant[] children_arr = new Variant[children_list.length];
            for (int i = 0; i < children_list.length; i++) {
                children_arr[i] = children_list[i];
            }

            layout = MenuLayoutItem () {
                id = 0,
                properties = root_props,
                children = children_arr
            };
        }

        public MenuGroupProperty[] get_group_properties (int[] ids, string[] property_names) throws DBusError, IOError {
            return {};
        }

        public void event (int id, string event_id, Variant data, uint32 timestamp) throws DBusError, IOError {
            if (event_id == "clicked") {
                item_clicked (id);
            }
        }

        public bool about_to_show (int id) throws DBusError, IOError {
            return false;
        }

        private static bool is_zh_locale () {
            unowned string[] langs = Intl.get_language_names ();
            if (langs.length > 0 && langs[0] != null) {
                return langs[0].ascii_down ().has_prefix ("zh");
            }
            unowned string? env = Environment.get_variable ("LC_MESSAGES")
                ?? Environment.get_variable ("LC_ALL")
                ?? Environment.get_variable ("LANG");
            return env != null && env.ascii_down ().has_prefix ("zh");
        }
    }

    public class TrayBridge : GLib.Object {
        private const string SNI_PATH = "/StatusNotifierItem";
        private const string MENU_PATH = "/MenuBar";
        private const string WATCHER_NAME = "org.kde.StatusNotifierWatcher";
        private const string WATCHER_PATH = "/StatusNotifierWatcher";
        private const string WATCHER_IFACE = "org.kde.StatusNotifierWatcher";

        private unowned DBusService dbus_service;
        private DBusConnection? conn = null;
        private SniExportObject sni_obj;
        private DBusMenuExportObject menu_obj;
        private uint sni_reg_id = 0;
        private uint menu_reg_id = 0;
        private uint watcher_id = 0;
        private ulong bus_acquired_id = 0;
        private bool fcitx_present = false;
        private bool watcher_present = false;

        public TrayBridge (DBusService service) {
            dbus_service = service;
            sni_obj = new SniExportObject ();
            menu_obj = new DBusMenuExportObject ();

            sni_obj.activated.connect (() => {
                toggle_input_method ();
            });

            menu_obj.item_clicked.connect ((id) => {
                if (id == DBusMenuExportObject.ID_TOGGLE) {
                    toggle_input_method ();
                } else if (id == DBusMenuExportObject.ID_CONFIGURE) {
                    dbus_service.emit_configure ();
                } else if (id == DBusMenuExportObject.ID_RESTART) {
                    dbus_service.emit_reload_config ();
                } else if (id == DBusMenuExportObject.ID_EXIT) {
                    dbus_service.emit_exit ();
                } else if (id >= DBusMenuExportObject.ID_PROP_BASE) {
                    int idx = id - DBusMenuExportObject.ID_PROP_BASE;
                    if (idx >= 0 && idx < menu_obj.props.length && menu_obj.props[idx] != null) {
                        dbus_service.emit_trigger_property (menu_obj.props[idx].key);
                    }
                }
            });

            bus_acquired_id = dbus_service.bus_acquired.connect (on_bus_acquired);

            watcher_id = Bus.watch_name (
                BusType.SESSION,
                WATCHER_NAME,
                BusNameWatcherFlags.NONE,
                () => {
                    watcher_present = true;
                    if (fcitx_present) {
                        if (sni_reg_id == 0) {
                            export_objects ();
                        }
                        register_with_watcher ();
                    }
                },
                () => {
                    watcher_present = false;
                }
            );
        }

        private void on_bus_acquired (DBusConnection connection) {
            conn = connection;
            if (fcitx_present) {
                export_objects ();
                if (watcher_present) {
                    register_with_watcher ();
                }
            }
        }

        public void set_active (bool is_active) {
            if (fcitx_present == is_active) {
                return;
            }
            fcitx_present = is_active;
            sni_obj.status = fcitx_present ? "Active" : "Passive";
            if (fcitx_present) {
                export_objects ();
                if (watcher_present) {
                    register_with_watcher ();
                }
            } else {
                unexport_objects ();
            }
        }

        public void destroy () {
            if (bus_acquired_id != 0) {
                if (SignalHandler.is_connected (dbus_service, bus_acquired_id)) {
                    dbus_service.disconnect (bus_acquired_id);
                }
                bus_acquired_id = 0;
            }
            unexport_objects ();
            if (watcher_id != 0) {
                Bus.unwatch_name (watcher_id);
                watcher_id = 0;
            }
        }

        public void on_properties_registered (string[] raw_props) {
            menu_obj.props.remove_range (0, menu_obj.props.length);
            foreach (unowned string raw in raw_props) {
                var parsed = KimProperty.parse (raw);
                if (parsed == null) {
                    continue;
                }
                if (parsed.key == "/Fcitx/im") {
                    apply_im_property (parsed);
                } else {
                    menu_obj.props.add (parsed);
                }
            }
            bump_menu ();
        }

        public void on_property_updated (string raw) {
            var parsed = KimProperty.parse (raw);
            if (parsed == null) {
                return;
            }
            if (parsed.key == "/Fcitx/im") {
                apply_im_property (parsed);
                bump_menu ();
                return;
            }
            for (int i = 0; i < menu_obj.props.length; i++) {
                if (menu_obj.props[i] != null && menu_obj.props[i].key == parsed.key) {
                    menu_obj.props[i] = parsed;
                    bump_menu ();
                    return;
                }
            }
            menu_obj.props.add (parsed);
            bump_menu ();
        }

        public void on_property_removed (string key) {
            for (int i = 0; i < menu_obj.props.length; i++) {
                if (menu_obj.props[i] != null && menu_obj.props[i].key == key) {
                    menu_obj.props.remove_index (i);
                    bump_menu ();
                    return;
                }
            }
        }

        private void apply_im_property (KimProperty im) {
            string new_title = im.label.length > 0 ? im.label : "Fcitx";
            string new_icon = im.icon.length > 0 ? im.icon : "input-keyboard-symbolic";
            string new_tip = im.tip;

            bool icon_changed = (new_icon != sni_obj.icon_name);
            bool title_changed = (new_title != sni_obj.title);
            bool tip_changed = (new_tip != sni_obj.tip_description);

            sni_obj.title = new_title;
            sni_obj.icon_name = new_icon;
            sni_obj.tip_description = new_tip;

            menu_obj.current_title = new_title;
            menu_obj.current_icon = new_icon;
            menu_obj.current_tip = new_tip;

            if (conn != null && sni_reg_id != 0) {
                if (icon_changed) {
                    sni_obj.new_icon ();
                }
                if (title_changed) {
                    sni_obj.new_title ();
                }
                if (tip_changed || title_changed) {
                    sni_obj.new_tool_tip ();
                }
            }
        }

        private void bump_menu () {
            menu_obj.revision++;
            if (conn != null && menu_reg_id != 0) {
                menu_obj.layout_updated (menu_obj.revision, 0);
            }
        }

        private void export_objects () {
            conn = dbus_service.get_connection ();
            if (conn == null) {
                return;
            }
            if (sni_reg_id == 0) {
                try {
                    sni_reg_id = conn.register_object (SNI_PATH, sni_obj);
                } catch (IOError e) {
                    warning ("gala-kimpanel: failed to export SNI: %s", e.message);
                }
            }
            if (menu_reg_id == 0) {
                try {
                    menu_reg_id = conn.register_object (MENU_PATH, menu_obj);
                } catch (IOError e) {
                    warning ("gala-kimpanel: failed to export dbusmenu: %s", e.message);
                }
            }
        }

        private void unexport_objects () {
            if (conn != null) {
                if (sni_reg_id != 0) {
                    conn.unregister_object (sni_reg_id);
                    sni_reg_id = 0;
                }
                if (menu_reg_id != 0) {
                    conn.unregister_object (menu_reg_id);
                    menu_reg_id = 0;
                }
            }
        }

        private void register_with_watcher () {
            if (conn == null || sni_reg_id == 0) {
                return;
            }
            conn.call.begin (
                WATCHER_NAME,
                WATCHER_PATH,
                WATCHER_IFACE,
                "RegisterStatusNotifierItem",
                new Variant ("(s)", SNI_PATH),
                null,
                DBusCallFlags.NONE,
                2000,
                null,
                (obj, res) => {
                    try {
                        conn.call.end (res);
                    } catch (Error e) {
                        debug ("gala-kimpanel: RegisterStatusNotifierItem failed: %s", e.message);
                    }
                }
            );
        }

        private void toggle_input_method () {
            if (conn == null) {
                return;
            }
            conn.call.begin (
                "org.fcitx.Fcitx5",
                "/controller",
                "org.fcitx.Fcitx.Controller1",
                "Toggle",
                null,
                null,
                DBusCallFlags.NONE,
                2000
            );
        }
    }
}
