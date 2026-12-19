/*
 * Native GTK3 Wingpanel Popover renderer for com.canonical.dbusmenu
 * SPDX-License-Identifier: MIT
 */

namespace Tray {
    internal class DBusMenuNode : Object {
        public int32 id { get; set; }
        public string label { get; set; default = ""; }
        public string item_type { get; set; default = "standard"; }
        public bool enabled { get; set; default = true; }
        public bool visible { get; set; default = true; }
        public string toggle_type { get; set; default = ""; }
        public int32 toggle_state { get; set; default = -1; }
        public string children_display { get; set; default = ""; }
        public Gee.ArrayList<DBusMenuNode> children { get; private set; }

        public DBusMenuNode () {
            children = new Gee.ArrayList<DBusMenuNode> ();
        }

        public bool has_submenu () {
            return children_display == "submenu" || children.size > 0;
        }
    }

    public class DBusMenuView : Gtk.Box {
        private const string DBUSMENU_INTERFACE = "com.canonical.dbusmenu";

        public signal void request_close ();
        public signal void request_activate ();

        private DBusConnection connection;
        private string bus_name;
        private string menu_path = "";
        private string fallback_title = "Application";

        private Gtk.Stack stack;
        private uint signal_sub_id = 0;
        private uint64 load_generation = 0;
        private bool is_open = false;

        public DBusMenuView (DBusConnection connection, string bus_name) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            this.connection = connection;
            this.bus_name = bus_name;
        }

        construct {
            width_request = 220;
            stack = new Gtk.Stack () {
                homogeneous = false,
                transition_type = Gtk.StackTransitionType.SLIDE_LEFT_RIGHT,
                transition_duration = 160
            };
            pack_start (stack, true, true, 0);
            show_all ();
        }

        public void rebind (string new_bus_name) {
            teardown ();
            bus_name = new_bus_name;
            menu_path = "";
        }

        public void set_fallback_title (string title) {
            if (title.strip () != "") {
                fallback_title = title.strip ();
            }
        }

        public void set_menu_path (string path) {
            string clean = path.strip ();
            if (clean == menu_path) {
                return;
            }
            unsubscribe ();
            menu_path = clean;
            if (menu_path != "" && menu_path != "/") {
                signal_sub_id = connection.signal_subscribe (
                    bus_name,
                    DBUSMENU_INTERFACE,
                    null,
                    menu_path,
                    null,
                    DBusSignalFlags.NONE,
                    (conn, sender, obj_path, iface, sig_name, parameters) => {
                        if (is_open && (sig_name == "LayoutUpdated" || sig_name == "ItemsPropertiesUpdated")) {
                            reload_menu ();
                        }
                    }
                );
            }
        }

        public void teardown () {
            is_open = false;
            load_generation++;
            unsubscribe ();
            clear_stack ();
        }

        public void on_opened () {
            is_open = true;
            reload_menu ();
        }

        public void on_closed () {
            is_open = false;
            load_generation++;
        }

        private void unsubscribe () {
            if (signal_sub_id != 0) {
                connection.signal_unsubscribe (signal_sub_id);
                signal_sub_id = 0;
            }
        }

        private void clear_stack () {
            foreach (var child in stack.get_children ()) {
                stack.remove (child);
                child.destroy ();
            }
        }

        private void reload_menu () {
            load_generation++;
            uint64 gen = load_generation;

            if (menu_path == "" || menu_path == "/") {
                render_fallback ();
                return;
            }

            fetch_layout_async.begin (gen);
        }

        private async void fetch_layout_async (uint64 gen) {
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
            } catch (Error e) {
                // optional
            }

            if (gen != load_generation) {
                return;
            }

            try {
                var args = new Variant.tuple ({
                    new Variant.int32 (0),
                    new Variant.int32 (-1),
                    new Variant.strv ({ "label", "enabled", "visible", "type", "toggle-type", "toggle-state", "children-display" })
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

                if (gen != load_generation) {
                    return;
                }

                var root_node = parse_node (reply.get_child_value (1));
                if (root_node.children.size == 0) {
                    render_fallback ();
                } else {
                    render_tree (root_node);
                }
            } catch (Error e) {
                if (gen == load_generation) {
                    render_fallback ();
                }
            }
        }

        private static DBusMenuNode parse_node (Variant v) {
            Variant cur = v.is_of_type (VariantType.VARIANT) ? v.get_variant () : v;
            var node = new DBusMenuNode ();
            if (!cur.is_container () || cur.n_children () < 3) {
                return node;
            }

            node.id = cur.get_child_value (0).get_int32 ();
            var props_v = cur.get_child_value (1);
            var children_v = cur.get_child_value (2);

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
                            node.label = strip_mnemonic (val.get_string ());
                        }
                        break;
                    case "type":
                        if (val.is_of_type (VariantType.STRING)) {
                            node.item_type = val.get_string ();
                        }
                        break;
                    case "enabled":
                        if (val.is_of_type (VariantType.BOOLEAN)) {
                            node.enabled = val.get_boolean ();
                        }
                        break;
                    case "visible":
                        if (val.is_of_type (VariantType.BOOLEAN)) {
                            node.visible = val.get_boolean ();
                        }
                        break;
                    case "toggle-type":
                        if (val.is_of_type (VariantType.STRING)) {
                            node.toggle_type = val.get_string ();
                        }
                        break;
                    case "toggle-state":
                        if (val.is_of_type (VariantType.INT32)) {
                            node.toggle_state = val.get_int32 ();
                        }
                        break;
                    case "children-display":
                        if (val.is_of_type (VariantType.STRING)) {
                            node.children_display = val.get_string ();
                        }
                        break;
                }
            }

            if (children_v.is_container ()) {
                var citer = children_v.iterator ();
                Variant? child = null;
                while ((child = citer.next_value ()) != null) {
                    node.children.add (parse_node (child));
                }
            }

            return node;
        }

        private static string strip_mnemonic (string raw) {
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
            return sb.str.strip ();
        }

        private void render_fallback () {
            clear_stack ();
            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            var btn = new Gtk.ModelButton () {
                text = fallback_title
            };
            btn.clicked.connect (() => {
                request_activate ();
                request_close ();
            });
            page.pack_start (btn, false, false, 0);
            stack.add_named (page, "root");
            stack.show_all ();
            stack.set_visible_child_name ("root");
        }

        private void render_tree (DBusMenuNode root) {
            clear_stack ();
            build_page ("root", null, "", root.children);
            stack.show_all ();
            stack.set_visible_child_name ("root");
        }

        private void build_page (string page_name, string? parent_page, string title, Gee.ArrayList<DBusMenuNode> items) {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);

            if (parent_page != null) {
                var back_btn = new Gtk.ModelButton () {
                    text = title != "" ? title : "Back",
                    inverted = true,
                    menu_name = parent_page
                };
                back_btn.clicked.connect (() => {
                    stack.set_visible_child_name (parent_page);
                });
                box.pack_start (back_btn, false, false, 0);
                box.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 0);
            }

            bool prev_was_sep = true;
            foreach (var item in items) {
                if (!item.visible) {
                    continue;
                }

                if (item.item_type == "separator") {
                    if (!prev_was_sep) {
                        box.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 2);
                        prev_was_sep = true;
                    }
                    continue;
                }

                if (item.label == "" && !item.has_submenu ()) {
                    continue;
                }
                prev_was_sep = false;

                if (item.has_submenu () && item.children.size > 0) {
                    string sub_name = "sub-%d".printf (item.id);
                    build_page (sub_name, page_name, item.label, item.children);

                    var sub_btn = new Gtk.ModelButton () {
                        text = item.label,
                        sensitive = item.enabled,
                        menu_name = sub_name
                    };
                    sub_btn.clicked.connect (() => {
                        stack.set_visible_child_name (sub_name);
                    });
                    box.pack_start (sub_btn, false, false, 0);
                    continue;
                }

                var btn = new Gtk.ModelButton () {
                    text = item.label,
                    sensitive = item.enabled
                };
                if (item.toggle_type == "checkmark") {
                    btn.role = Gtk.ButtonRole.CHECK;
                    btn.active = (item.toggle_state == 1);
                } else if (item.toggle_type == "radio") {
                    btn.role = Gtk.ButtonRole.RADIO;
                    btn.active = (item.toggle_state == 1);
                }

                int32 item_id = item.id;
                btn.clicked.connect (() => {
                    send_click_event (item_id);
                    request_close ();
                });
                box.pack_start (btn, false, false, 0);
            }

            stack.add_named (box, page_name);
        }

        private void send_click_event (int32 item_id) {
            if (menu_path == "" || menu_path == "/") {
                return;
            }
            uint32 ts = (uint32) ((get_monotonic_time () / 1000) & 0xFFFFFFFF);
            var args = new Variant.tuple ({
                new Variant.int32 (item_id),
                new Variant.string ("clicked"),
                new Variant.variant (new Variant.int32 (0)),
                new Variant.uint32 (ts)
            });

            connection.call.begin (
                bus_name,
                menu_path,
                DBUSMENU_INTERFACE,
                "Event",
                args,
                null,
                DBusCallFlags.NONE,
                2500,
                null,
                (obj, res) => {
                    try {
                        connection.call.end (res);
                    } catch (Error e) {
                        debug ("wingpanel-tray(gtk3): menu Event failed: %s", e.message);
                    }
                }
            );
        }
    }
}
