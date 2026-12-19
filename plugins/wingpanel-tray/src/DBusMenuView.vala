/*
 * Native Pantheon 8 GTK4 com.canonical.dbusmenu Popover Renderer
 * SPDX-License-Identifier: MIT
 */

namespace Tray {
    private class TrayMenuButton : Gtk.Button {
        class construct {
            set_css_name ("modelbutton");
        }

        construct {
            accessible_role = Gtk.AccessibleRole.MENU_ITEM;
            hexpand = true;
        }
    }

    private class MenuNode : Object {
        public int32 id = 0;
        public string item_type = "standard";
        public string label = "";
        public bool enabled = true;
        public bool visible = true;
        public string icon_name = "";
        public Bytes? icon_data = null;
        public string toggle_type = "";
        public int32 toggle_state = -1;
        public string children_display = "";
        public Gee.ArrayList<MenuNode> children = new Gee.ArrayList<MenuNode> ();
    }

    public class DBusMenuView : Gtk.Box {
        private const string DBUSMENU_INTERFACE = "com.canonical.dbusmenu";

        public signal void request_close ();
        public signal void request_activate ();

        private DBusConnection connection;
        private string bus_name;
        private string menu_path = "";
        private string fallback_title = "";

        private Gtk.Stack stack;
        private Gtk.Box root_list;
        private Gtk.ScrolledWindow root_scroll;

        private uint layout_sub_id = 0;
        private uint refresh_timeout_id = 0;
        private bool is_open = false;
        private bool destroyed = false;

        private Gee.HashMap<string, Gtk.Widget> subpages;
        private Gee.HashMap<int32, MenuNode> node_map;

        public DBusMenuView (DBusConnection connection, string bus_name) {
            Object (
                orientation: Gtk.Orientation.VERTICAL,
                spacing: 0
            );
            this.connection = connection;
            this.bus_name = bus_name;
        }

        construct {
            subpages = new Gee.HashMap<string, Gtk.Widget> ();
            node_map = new Gee.HashMap<int32, MenuNode> ();

            width_request = 220;

            stack = new Gtk.Stack () {
                transition_type = Gtk.StackTransitionType.SLIDE_LEFT_RIGHT,
                transition_duration = 160,
                hhomogeneous = false,
                vhomogeneous = false,
                hexpand = true
            };

            root_list = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                margin_top = 4,
                margin_bottom = 4,
                hexpand = true
            };

            root_scroll = new Gtk.ScrolledWindow () {
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                vscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
                propagate_natural_height = true,
                max_content_height = 480,
                child = root_list
            };

            stack.add_named (root_scroll, "root");
            stack.visible_child_name = "root";
            append (stack);
        }

        public void rebind (string new_bus_name) {
            if (refresh_timeout_id != 0) {
                Source.remove (refresh_timeout_id);
                refresh_timeout_id = 0;
            }
            unsubscribe_signals ();
            is_open = false;
            destroyed = false;
            bus_name = new_bus_name;
            menu_path = "";
            fallback_title = "";
            clear_subpages ();
            clear_box (root_list);
        }

        public void set_fallback_title (string title) {
            fallback_title = title;
            if (!has_menu () && root_list.get_first_child () == null) {
                populate_fallback ();
            }
        }

        public bool has_menu () {
            return menu_path != "" && menu_path != "/";
        }

        public void set_menu_path (string path) {
            if (path == menu_path) {
                return;
            }

            unsubscribe_signals ();
            menu_path = path;

            if (!has_menu ()) {
                clear_subpages ();
                populate_fallback ();
                return;
            }

            layout_sub_id = connection.signal_subscribe (
                bus_name,
                DBUSMENU_INTERFACE,
                "LayoutUpdated",
                menu_path,
                null,
                DBusSignalFlags.NONE,
                () => {
                    if (is_open) {
                        schedule_refresh ();
                    }
                }
            );

            // Preload menu once so first popover open is instantaneous
            fetch_layout (0, false);
        }

        public void on_opened () {
            is_open = true;
            stack.visible_child_name = "root";

            if (!has_menu ()) {
                populate_fallback ();
                return;
            }

            about_to_show_and_refresh (0, "root");
        }

        public void on_closed () {
            is_open = false;
            stack.visible_child_name = "root";
        }

        public void teardown () {
            destroyed = true;
            if (refresh_timeout_id != 0) {
                Source.remove (refresh_timeout_id);
                refresh_timeout_id = 0;
            }
            unsubscribe_signals ();
        }

        private void unsubscribe_signals () {
            if (layout_sub_id != 0) {
                connection.signal_unsubscribe (layout_sub_id);
                layout_sub_id = 0;
            }
        }

        private void schedule_refresh () {
            if (destroyed || refresh_timeout_id != 0) {
                return;
            }
            refresh_timeout_id = Timeout.add (50, () => {
                refresh_timeout_id = 0;
                if (!destroyed && has_menu ()) {
                    fetch_layout (0, false);
                }
                return Source.REMOVE;
            });
        }

        private void about_to_show_and_refresh (int32 parent_id, string target_page) {
            if (destroyed || !has_menu ()) {
                return;
            }

            connection.call.begin (
                bus_name,
                menu_path,
                DBUSMENU_INTERFACE,
                "AboutToShow",
                new Variant ("(i)", parent_id),
                new VariantType ("(b)"),
                DBusCallFlags.NONE,
                1500,
                null,
                (obj, res) => {
                    if (destroyed) {
                        return;
                    }
                    try {
                        connection.call.end (res);
                    } catch (Error e) {
                        // Many apps omit or don't require AboutToShow; still fetch layout
                        debug ("wingpanel-tray: AboutToShow(%d) ignored: %s", parent_id, e.message);
                    }
                    fetch_layout (parent_id, target_page != "root");
                }
            );
        }

        private void fetch_layout (int32 parent_id, bool navigate_to_subpage) {
            if (destroyed || !has_menu ()) {
                return;
            }

            var args = new Variant.tuple ({
                new Variant.int32 (parent_id),
                new Variant.int32 (-1),
                new Variant.strv ({})
            });

            connection.call.begin (
                bus_name,
                menu_path,
                DBUSMENU_INTERFACE,
                "GetLayout",
                args,
                new VariantType ("(u(ia{sv}av))"),
                DBusCallFlags.NONE,
                3000,
                null,
                (obj, res) => {
                    if (destroyed) {
                        return;
                    }
                    try {
                        var reply = connection.call.end (res);
                        var layout_variant = reply.get_child_value (1);
                        var parsed = parse_node (layout_variant);

                        if (parent_id == 0) {
                            rebuild_root (parsed);
                        } else {
                            node_map[parent_id] = parsed;
                            string page_name = "sub-%d".printf (parent_id);
                            string title = parsed.label != "" ? strip_mnemonic (parsed.label) : "菜单";
                            rebuild_subpage (page_name, title, parsed, "root");
                            if (navigate_to_subpage && stack.get_child_by_name (page_name) != null) {
                                stack.visible_child_name = page_name;
                            }
                        }
                    } catch (Error e) {
                        debug ("wingpanel-tray: GetLayout(%d) failed for %s: %s", parent_id, bus_name, e.message);
                        if (parent_id == 0) {
                            populate_fallback ();
                        }
                    }
                }
            );
        }

        private MenuNode parse_node (Variant v) {
            var node = new MenuNode ();
            Variant cur = v.is_of_type (VariantType.VARIANT) ? v.get_variant () : v;
            if (!cur.is_container () || cur.n_children () < 3) {
                return node;
            }

            node.id = cur.get_child_value (0).get_int32 ();

            var props_v = cur.get_child_value (1);
            var props_iter = props_v.iterator ();
            string? key = null;
            Variant? val = null;
            while (props_iter.next ("{sv}", &key, &val)) {
                if (key == null || val == null) {
                    continue;
                }
                switch (key) {
                    case "type":
                        if (val.is_of_type (VariantType.STRING)) {
                            node.item_type = val.get_string ();
                        }
                        break;
                    case "label":
                        if (val.is_of_type (VariantType.STRING)) {
                            node.label = val.get_string ();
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
                    case "icon-name":
                        if (val.is_of_type (VariantType.STRING)) {
                            node.icon_name = val.get_string ();
                        }
                        break;
                    case "icon-data":
                        if (val.is_of_type (VariantType.BYTESTRING)) {
                            unowned uint8[] raw = (uint8[]) val.get_data ();
                            if (val.get_size () > 0) {
                                uint8[] copy = new uint8[val.get_size ()];
                                Memory.copy (copy, raw, val.get_size ());
                                node.icon_data = new Bytes.take ((owned) copy);
                            }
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

            var children_v = cur.get_child_value (2);
            var child_iter = children_v.iterator ();
            Variant? child_val = null;
            while ((child_val = child_iter.next_value ()) != null) {
                var child_node = parse_node (child_val);
                node.children.add (child_node);
            }

            return node;
        }

        private void clear_box (Gtk.Box box) {
            Gtk.Widget? child = box.get_first_child ();
            while (child != null) {
                var next = child.get_next_sibling ();
                box.remove (child);
                child = next;
            }
        }

        private void clear_subpages () {
            stack.visible_child_name = "root";
            foreach (var w in subpages.values) {
                stack.remove (w);
            }
            subpages.clear ();
            node_map.clear ();
        }

        private void populate_fallback () {
            clear_box (root_list);

            string title = fallback_title != "" ? fallback_title : "应用程序";
            var header = new Gtk.Label (title) {
                xalign = 0.0f,
                margin_start = 12,
                margin_end = 12,
                margin_top = 4,
                margin_bottom = 4,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 32
            };
            header.add_css_class ("dim-label");
            root_list.append (header);

            var sep = new Gtk.Separator (Gtk.Orientation.HORIZONTAL) {
                margin_top = 2,
                margin_bottom = 2
            };
            root_list.append (sep);

            var btn = new TrayMenuButton ();
            var lbl = new Gtk.Label ("打开 %s".printf (title)) {
                xalign = 0.0f,
                hexpand = true,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 32
            };
            btn.child = lbl;
            btn.clicked.connect (() => {
                request_close ();
                request_activate ();
            });
            root_list.append (btn);
        }

        private void rebuild_root (MenuNode root) {
            clear_subpages ();
            clear_box (root_list);

            int added = populate_menu_list (root_list, root.children, "root");
            if (added == 0) {
                populate_fallback ();
            }
        }

        private void rebuild_subpage (string page_name, string title, MenuNode parent_node, string back_page) {
            if (subpages.has_key (page_name)) {
                stack.remove (subpages[page_name]);
                subpages.unset (page_name);
            }

            var page_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                margin_top = 4,
                margin_bottom = 4,
                hexpand = true
            };

            var back_btn = new TrayMenuButton ();
            var back_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            back_row.append (new Gtk.Image.from_icon_name ("go-previous-symbolic") {
                pixel_size = 16
            });
            var back_lbl = new Gtk.Label (title) {
                xalign = 0.0f,
                hexpand = true,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 28
            };
            back_lbl.add_css_class ("heading");
            back_row.append (back_lbl);
            back_btn.child = back_row;
            back_btn.clicked.connect (() => {
                stack.visible_child_name = back_page;
            });
            page_box.append (back_btn);

            page_box.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL) {
                margin_top = 4,
                margin_bottom = 4
            });

            var list_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                hexpand = true
            };
            populate_menu_list (list_box, parent_node.children, page_name);

            var scroll = new Gtk.ScrolledWindow () {
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                vscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
                propagate_natural_height = true,
                max_content_height = 440,
                child = list_box
            };
            page_box.append (scroll);

            stack.add_named (page_box, page_name);
            subpages[page_name] = page_box;
        }

        private int populate_menu_list (Gtk.Box container, Gee.ArrayList<MenuNode> nodes, string current_page) {
            int added_items = 0;
            bool pending_separator = false;

            foreach (var node in nodes) {
                if (!node.visible) {
                    continue;
                }

                if (node.item_type == "separator") {
                    if (added_items > 0) {
                        pending_separator = true;
                    }
                    continue;
                }

                if (pending_separator) {
                    container.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL) {
                        margin_top = 4,
                        margin_bottom = 4
                    });
                    pending_separator = false;
                }

                bool has_submenu = (node.children_display == "submenu") || (node.children.size > 0);
                var btn = new TrayMenuButton () {
                    sensitive = node.enabled
                };

                var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
                    hexpand = true
                };

                // Optional checkmark / radio toggle glyph
                if (node.toggle_type == "checkmark" || node.toggle_type == "radio") {
                    var toggle_img = new Gtk.Image () {
                        pixel_size = 16,
                        width_request = 16,
                        valign = Gtk.Align.CENTER
                    };
                    if (node.toggle_type == "checkmark") {
                        if (node.toggle_state == 1) {
                            toggle_img.icon_name = "object-select-symbolic";
                        } else if (node.toggle_state == -1) {
                            toggle_img.icon_name = "list-remove-symbolic";
                        }
                    } else if (node.toggle_type == "radio") {
                        if (node.toggle_state == 1) {
                            toggle_img.icon_name = "radio-checked-symbolic";
                        } else {
                            toggle_img.icon_name = "radio-symbolic";
                        }
                    }
                    row.append (toggle_img);
                }

                // Optional item icon
                var item_icon = build_item_icon (node);
                if (item_icon != null) {
                    row.append (item_icon);
                }

                var label = new Gtk.Label (node.label) {
                    use_underline = true,
                    xalign = 0.0f,
                    hexpand = true,
                    ellipsize = Pango.EllipsizeMode.END,
                    max_width_chars = 34
                };
                row.append (label);

                if (has_submenu) {
                    row.append (new Gtk.Image.from_icon_name ("go-next-symbolic") {
                        pixel_size = 16,
                        valign = Gtk.Align.CENTER
                    });

                    string sub_page_name = "sub-%d".printf (node.id);
                    string clean_title = strip_mnemonic (node.label);
                    node_map[node.id] = node;
                    if (node.children.size > 0) {
                        rebuild_subpage (sub_page_name, clean_title, node, current_page);
                    }

                    int32 submenu_id = node.id;
                    btn.clicked.connect (() => {
                        if (subpages.has_key (sub_page_name)) {
                            stack.visible_child_name = sub_page_name;
                        }
                        // Notify app AboutToShow so lazy submenus (Fcitx5, Steam) populate
                        connection.call.begin (
                            bus_name,
                            menu_path,
                            DBUSMENU_INTERFACE,
                            "AboutToShow",
                            new Variant ("(i)", submenu_id),
                            new VariantType ("(b)"),
                            DBusCallFlags.NONE,
                            1500,
                            null,
                            (obj, res) => {
                                if (destroyed) {
                                    return;
                                }
                                bool need_update = !subpages.has_key (sub_page_name);
                                try {
                                    var r = connection.call.end (res);
                                    if (r.get_child_value (0).get_boolean ()) {
                                        need_update = true;
                                    }
                                } catch (Error e) {
                                    // ignore
                                }
                                if (need_update) {
                                    fetch_subpage_for_back (submenu_id, clean_title, current_page);
                                }
                            }
                        );
                    });
                } else {
                    int32 clicked_id = node.id;
                    btn.clicked.connect (() => {
                        request_close ();
                        send_click_event (clicked_id);
                    });
                }

                btn.child = row;
                container.append (btn);
                added_items++;
            }

            return added_items;
        }

        private void fetch_subpage_for_back (int32 submenu_id, string title, string back_page) {
            if (destroyed || !has_menu ()) {
                return;
            }
            var args = new Variant.tuple ({
                new Variant.int32 (submenu_id),
                new Variant.int32 (-1),
                new Variant.strv ({})
            });

            connection.call.begin (
                bus_name,
                menu_path,
                DBUSMENU_INTERFACE,
                "GetLayout",
                args,
                new VariantType ("(u(ia{sv}av))"),
                DBusCallFlags.NONE,
                3000,
                null,
                (obj, res) => {
                    if (destroyed) {
                        return;
                    }
                    try {
                        var reply = connection.call.end (res);
                        var parsed = parse_node (reply.get_child_value (1));
                        string page_name = "sub-%d".printf (submenu_id);
                        rebuild_subpage (page_name, title, parsed, back_page);
                        stack.visible_child_name = page_name;
                    } catch (Error e) {
                        debug ("wingpanel-tray: lazy submenu GetLayout(%d) failed: %s", submenu_id, e.message);
                    }
                }
            );
        }

        private void send_click_event (int32 item_id) {
            if (destroyed || !has_menu ()) {
                return;
            }

            uint32 timestamp = (uint32) ((get_monotonic_time () / 1000) & 0xFFFFFFFF);
            var data = new Variant.int32 (0);

            var args = new Variant.tuple ({
                new Variant.int32 (item_id),
                new Variant.string ("clicked"),
                new Variant.variant (data),
                new Variant.uint32 (timestamp)
            });

            connection.call.begin (
                bus_name,
                menu_path,
                DBUSMENU_INTERFACE,
                "Event",
                args,
                null,
                DBusCallFlags.NONE,
                3000,
                null,
                (obj, res) => {
                    try {
                        connection.call.end (res);
                    } catch (Error e) {
                        debug ("wingpanel-tray: Event(%d, clicked) failed: %s", item_id, e.message);
                    }
                }
            );
        }

        private Gtk.Image? build_item_icon (MenuNode node) {
            if (node.icon_data != null && node.icon_data.get_size () > 0) {
                try {
                    var tex = Gdk.Texture.from_bytes (node.icon_data);
                    var img = new Gtk.Image.from_paintable (tex) {
                        pixel_size = 16,
                        valign = Gtk.Align.CENTER
                    };
                    return img;
                } catch (Error e) {
                    // fall through to icon_name
                }
            }

            if (node.icon_name != "") {
                if (node.icon_name.has_prefix ("/") && FileUtils.test (node.icon_name, FileTest.IS_REGULAR)) {
                    try {
                        var tex = Gdk.Texture.from_filename (node.icon_name);
                        return new Gtk.Image.from_paintable (tex) {
                            pixel_size = 16,
                            valign = Gtk.Align.CENTER
                        };
                    } catch (Error e) {
                        // ignore
                    }
                }

                var img = new Gtk.Image () {
                    pixel_size = 16,
                    valign = Gtk.Align.CENTER
                };
                string icon_name = node.icon_name;
                bool is_fcitx_icon = icon_name.has_prefix ("fcitx") || icon_name.has_prefix ("org.fcitx.");
                int scale = img.get_scale_factor ();
                if (scale <= 1) {
                    int view_scale = this.get_scale_factor ();
                    if (view_scale > scale) {
                        scale = view_scale;
                    }
                }
                if (scale < 1) {
                    scale = 1;
                }
                if (UserIconTheme.get_default ().apply_to_image (img, icon_name, 16, scale, is_fcitx_icon, is_fcitx_icon)) {
                    img.notify["scale-factor"].connect ((obj, pspec) => {
                        unowned Gtk.Image target = (Gtk.Image) obj;
                        int s = target.get_scale_factor ();
                        if (s < 1) {
                            s = 1;
                        }
                        UserIconTheme.get_default ().apply_to_image (target, icon_name, 16, s, is_fcitx_icon, is_fcitx_icon);
                    });
                    return img;
                }
            }

            return null;
        }

        private static string strip_mnemonic (string s) {
            var sb = new StringBuilder ();
            for (int i = 0; i < s.length; i++) {
                if (s[i] == '_') {
                    if (i + 1 < s.length && s[i + 1] == '_') {
                        sb.append_c ('_');
                        i++;
                    }
                } else {
                    sb.append_c (s[i]);
                }
            }
            return sb.str;
        }
    }
}
