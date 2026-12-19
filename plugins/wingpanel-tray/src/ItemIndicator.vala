/*
 * Per-StatusNotifierItem Wingpanel.Indicator implementation
 * Handles IconName, IconThemePath, IconPixmap (ARGB32), ToolTip, Title, Status,
 * left/right/middle click, scroll, and native DBusMenu popover.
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
                unowned var display = Gdk.Display.get_default ();
                if (display != null) {
                    name = Gtk.IconTheme.get_for_display (display).theme_name;
                }
            }
            if (name != "" && name != active_theme_name) {
                active_theme_name = name;
                custom_theme.set_theme_name (name);
            }
        }

        private bool lookup_in_theme (
            Gtk.Image image,
            string icon_name,
            int pixel_size,
            int scale,
            bool prefer_symbolic
        ) {
            unowned var display = Gdk.Display.get_default ();
            Gtk.IconTheme? display_theme = display != null ? Gtk.IconTheme.get_for_display (display) : null;
            bool wingpanel_overrode_theme = (
                display_theme != null &&
                active_theme_name != "" &&
                display_theme.theme_name != active_theme_name
            );

            // 1. Check user's configured GSettings icon theme first (e.g. elementary-pantheon-milo)
            //    since io.elementary.wingpanel hardcodes gtk-icon-theme-name="elementary".
            if (wingpanel_overrode_theme) {
                if (prefer_symbolic && !icon_name.has_suffix ("-symbolic") && custom_theme.has_icon (icon_name + "-symbolic")) {
                    var p = custom_theme.lookup_icon (
                        icon_name + "-symbolic",
                        null,
                        pixel_size,
                        scale,
                        Gtk.TextDirection.NONE,
                        Gtk.IconLookupFlags.FORCE_SYMBOLIC
                    );
                    if (p != null) {
                        image.set_from_paintable (p);
                        return true;
                    }
                }
                if (custom_theme.has_icon (icon_name)) {
                    var flags = icon_name.has_suffix ("-symbolic")
                        ? Gtk.IconLookupFlags.FORCE_SYMBOLIC
                        : Gtk.IconLookupFlags.NONE;
                    var p = custom_theme.lookup_icon (
                        icon_name,
                        null,
                        pixel_size,
                        scale,
                        Gtk.TextDirection.NONE,
                        flags
                    );
                    if (p != null) {
                        image.set_from_paintable (p);
                        return true;
                    }
                }
            }

            // 2. Standard display IconTheme lookup
            if (display_theme != null) {
                if (prefer_symbolic && !icon_name.has_suffix ("-symbolic") && display_theme.has_icon (icon_name + "-symbolic")) {
                    image.set_from_icon_name (icon_name + "-symbolic");
                    return true;
                }
                if (display_theme.has_icon (icon_name)) {
                    image.set_from_icon_name (icon_name);
                    return true;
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

            // Prefer dedicated Pantheon symbolic English keycap [A] for Fcitx keyboard mode
            // without overriding generic input-keyboard-symbolic in Settings/apps.
            if (is_fcitx && (name == "input-keyboard-symbolic" || name == "input-keyboard")) {
                if (lookup_in_theme (image, "fcitx-kbd-symbolic", pixel_size, eff_scale, true)) {
                    return true;
                }
            }

            return lookup_in_theme (image, name, pixel_size, eff_scale, prefer_symbolic);
        }
    }

    internal class TraySettings : Object {
        private static TraySettings? instance = null;

        public signal void changed ();

        public bool tray_left_click_activate { get; private set; default = true; }
        public bool tray_monochrome_icons { get; private set; default = true; }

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
                    if (!matches) {
                        return;
                    }
                    if (event_type == FileMonitorEvent.CHANGED ||
                        event_type == FileMonitorEvent.CHANGES_DONE_HINT ||
                        event_type == FileMonitorEvent.CREATED ||
                        event_type == FileMonitorEvent.DELETED ||
                        event_type == FileMonitorEvent.MOVED_IN ||
                        event_type == FileMonitorEvent.RENAMED) {
                        reload ();
                    }
                });
            } catch (Error e) {
                debug ("wingpanel-tray: failed to monitor %s: %s", config_dir, e.message);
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
                        if (k == "tray_left_click_activate") {
                            activate = !(v == "false" || v == "0" || v == "no" || v == "off");
                        } else if (k == "tray_monochrome_icons") {
                            mono = !(v == "false" || v == "0" || v == "no" || v == "off");
                        }
                    }
                }
            } catch (Error e) {
                debug ("wingpanel-tray: failed to read settings.conf: %s", e.message);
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

        // Cached SNI properties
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

            if (display_box != null) {
                display_box.remove_css_class ("tray-symbolic");
            }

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

        public void start () {
            bind (bus_name, object_path);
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

        private void disconnect_theme_handler () {
            if (icon_theme_changed_id != 0) {
                SignalHandler.disconnect (UserIconTheme.get_default (), icon_theme_changed_id);
                icon_theme_changed_id = 0;
            }
            if (tray_settings_changed_id != 0) {
                SignalHandler.disconnect (TraySettings.get_default (), tray_settings_changed_id);
                tray_settings_changed_id = 0;
            }
        }

        public override void dispose () {
            disconnect_theme_handler ();
            detach_internal (false);
            base.dispose ();
        }

        ~ItemIndicator () {
            disconnect_theme_handler ();
        }

        private void attach_system_im_css_classes () {
            if (!is_system_im_slot || display_box == null) {
                return;
            }
            display_box.add_css_class ("system-im-indicator");
            unowned Gtk.Widget? revealer = display_box.get_parent ();
            if (revealer != null) {
                revealer.add_css_class ("system-im-indicator");
                unowned Gtk.Widget? entry = revealer.get_parent ();
                if (entry != null) {
                    entry.add_css_class ("system-im-indicator");
                }
            }
        }

        public override Gtk.Widget get_display_widget () {
            if (display_box == null) {
                display_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
                    valign = Gtk.Align.CENTER,
                    halign = Gtk.Align.CENTER
                };
                display_box.add_css_class ("tray-item");
                if (is_system_im_slot) {
                    display_box.add_css_class ("tray-im-item");
                    display_box.add_css_class ("tray-system-im");
                    display_box.add_css_class ("system-im-indicator");
                    display_box.notify["parent"].connect (() => {
                        attach_system_im_css_classes ();
                    });
                    display_box.realize.connect (() => {
                        attach_system_im_css_classes ();
                    });
                    display_box.map.connect (() => {
                        attach_system_im_css_classes ();
                    });
                } else {
                    display_box.add_css_class ("tray-app-item");
                }

                icon_image = new Gtk.Image () {
                    pixel_size = ICON_PIXEL_SIZE,
                    valign = Gtk.Align.CENTER,
                    halign = Gtk.Align.CENTER
                };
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
                display_box.append (icon_image);

                ayatana_label = new Gtk.Label ("") {
                    valign = Gtk.Align.CENTER,
                    visible = false
                };
                display_box.append (ayatana_label);

                setup_input_controllers (display_box);
                apply_ui_state ();
            }

            return display_box;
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

        private void setup_input_controllers (Gtk.Widget target) {
            // Ensure live settings watcher is initialized
            TraySettings.get_default ();

            // Left click: direct window wake (including Electron/AppIndicator apps with ItemIsMenu=true)
            // when tray_left_click_activate=true; pure menu/IME indicators keep menu/toggle behavior.
            var left_click = new Gtk.GestureClick () {
                button = Gdk.BUTTON_PRIMARY
            };
            left_click.pressed.connect ((gesture, n_press, x, y) => {
                bool direct_activate = TraySettings.get_default ().tray_left_click_activate;
                if (!direct_activate || is_pure_menu_indicator ()) {
                    if (!item_is_menu) {
                        gesture.set_state (Gtk.EventSequenceState.CLAIMED);
                        call_activate (true);
                    }
                    // When item_is_menu == true, let event bubble to Wingpanel's IndicatorEntry
                    // so Wingpanel opens its native IndicatorPopover cleanly.
                    return;
                }

                gesture.set_state (Gtk.EventSequenceState.CLAIMED);
                if (!item_is_menu && has_item_is_menu_prop && !is_ayatana_appindicator ()) {
                    call_activate_with_smart_fallback ();
                } else {
                    wake_via_dbusmenu_then_activate_or_popover ();
                }
            });
            target.add_controller (left_click);

            // Right click: Open native DBusMenu popover if available, else ContextMenu(x, y)
            var right_click = new Gtk.GestureClick () {
                button = Gdk.BUTTON_SECONDARY
            };
            right_click.pressed.connect ((gesture, n_press, x, y) => {
                gesture.set_state (Gtk.EventSequenceState.CLAIMED);
                if (has_dbusmenu ()) {
                    toggle_wingpanel_popover ();
                } else {
                    call_context_menu ();
                }
            });
            target.add_controller (right_click);

            // Middle click: SecondaryActivate(x, y)
            var middle_click = new Gtk.GestureClick () {
                button = Gdk.BUTTON_MIDDLE
            };
            middle_click.pressed.connect ((gesture, n_press, x, y) => {
                gesture.set_state (Gtk.EventSequenceState.CLAIMED);
                call_secondary_activate ();
            });
            target.add_controller (middle_click);

            // Scroll wheel: Scroll(delta, orientation)
            var scroll = new Gtk.EventControllerScroll (
                Gtk.EventControllerScrollFlags.VERTICAL | Gtk.EventControllerScrollFlags.HORIZONTAL
            );
            scroll.scroll.connect ((dx, dy) => {
                if (dy.abs () > 0.01) {
                    call_scroll ((int32) Math.round (dy * 120.0), "vertical");
                    return Gdk.EVENT_STOP;
                }
                if (dx.abs () > 0.01) {
                    call_scroll ((int32) Math.round (dx * 120.0), "horizontal");
                    return Gdk.EVENT_STOP;
                }
                return Gdk.EVENT_PROPAGATE;
            });
            target.add_controller (scroll);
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
                        debug ("wingpanel-tray: Activate failed for %s (%s), trying DBusMenu wake", bus_name, e.message);
                        if (active && gen == generation) {
                            if (has_dbusmenu ()) {
                                wake_via_dbusmenu_async.begin (gen, false);
                            }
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

            // Best-effort AboutToShow(0) so lazy menus populate
            try {
                yield connection.call (
                    bus_name,
                    menu_path,
                    DBUSMENU_INTERFACE,
                    "AboutToShow",
                    new Variant ("(i)", 0),
                    new VariantType ("(b)"),
                    DBusCallFlags.NONE,
                    1000,
                    null
                );
            } catch (Error e) {
                // optional
            }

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
                    3000,
                    null
                );

                if (!active || gen != generation) {
                    return;
                }

                var root_node = reply.get_child_value (1);
                int32 target_id = find_wake_menu_item_id (root_node);
                if (target_id >= 0) {
                    uint32 timestamp = (uint32) ((get_monotonic_time () / 1000) & 0xFFFFFFFF);
                    var event_args = new Variant.tuple ({
                        new Variant.int32 (target_id),
                        new Variant.string ("clicked"),
                        new Variant.variant (new Variant.int32 (0)),
                        new Variant.uint32 (timestamp)
                    });
                    yield connection.call (
                        bus_name,
                        menu_path,
                        DBUSMENU_INTERFACE,
                        "Event",
                        event_args,
                        null,
                        DBusCallFlags.NONE,
                        3000,
                        null
                    );
                    return;
                }
            } catch (Error e) {
                debug ("wingpanel-tray: DBusMenu wake failed for %s: %s", bus_name, e.message);
            }

            if (!active || gen != generation) {
                return;
            }

            if (fallback_to_activate) {
                call_activate (true);
            } else {
                toggle_wingpanel_popover ();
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

        private void call_activate (bool fallback_to_menu) {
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
                        debug ("wingpanel-tray: Activate failed for %s: %s", bus_name, e.message);
                        if (fallback_to_menu && has_dbusmenu () && active && gen == generation) {
                            toggle_wingpanel_popover ();
                        }
                    }
                }
            );
        }

        private void call_secondary_activate () {
            if (!active) {
                return;
            }

            connection.call.begin (
                bus_name,
                object_path,
                SNI_INTERFACE,
                "SecondaryActivate",
                new Variant ("(ii)", 0, 0),
                null,
                DBusCallFlags.NONE,
                3000,
                null,
                (obj, res) => {
                    try {
                        connection.call.end (res);
                    } catch (Error e) {
                        debug ("wingpanel-tray: SecondaryActivate failed for %s: %s", bus_name, e.message);
                    }
                }
            );
        }

        private void call_context_menu () {
            if (!active) {
                return;
            }
            uint64 gen = generation;

            connection.call.begin (
                bus_name,
                object_path,
                SNI_INTERFACE,
                "ContextMenu",
                new Variant ("(ii)", 0, 0),
                null,
                DBusCallFlags.NONE,
                3000,
                null,
                (obj, res) => {
                    try {
                        connection.call.end (res);
                    } catch (Error e) {
                        debug ("wingpanel-tray: ContextMenu failed for %s: %s", bus_name, e.message);
                        if (has_dbusmenu () && active && gen == generation) {
                            toggle_wingpanel_popover ();
                        }
                    }
                }
            );
        }

        private void call_scroll (int32 delta, string orientation) {
            if (!active) {
                return;
            }

            connection.call.begin (
                bus_name,
                object_path,
                SNI_INTERFACE,
                "Scroll",
                new Variant ("(is)", delta, orientation),
                null,
                DBusCallFlags.NONE,
                2000,
                null,
                (obj, res) => {
                    try {
                        connection.call.end (res);
                    } catch (Error e) {
                        debug ("wingpanel-tray: Scroll failed for %s: %s", bus_name, e.message);
                    }
                }
            );
        }

        private void on_sni_signal (
            DBusConnection conn,
            string? sender_name,
            string object_path,
            string interface_name,
            string signal_name,
            Variant parameters
        ) {
            if (!active) {
                return;
            }

            switch (signal_name) {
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
            if (!active || refresh_timeout_id != 0) {
                return;
            }
            refresh_timeout_id = Timeout.add (30, () => {
                refresh_timeout_id = 0;
                refresh_properties ();
                return Source.REMOVE;
            });
        }

        public void refresh_properties () {
            if (!active) {
                return;
            }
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
                    if (!active || gen != generation) {
                        return;
                    }
                    try {
                        var reply = connection.call.end (res);
                        var dict = reply.get_child_value (0);
                        parse_properties_dict (dict);
                        finish_refresh ();
                    } catch (Error e) {
                        if (e is DBusError.SERVICE_UNKNOWN || e is DBusError.NAME_HAS_NO_OWNER || e is DBusError.UNKNOWN_OBJECT) {
                            vanished ();
                            return;
                        }
                        debug ("wingpanel-tray: GetAll failed for %s%s (%s), falling back to individual Get", bus_name, object_path, e.message);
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
                    bus_name,
                    object_path,
                    "org.freedesktop.DBus.Properties",
                    "Get",
                    new Variant ("(ss)", SNI_INTERFACE, prop_copy),
                    new VariantType ("(v)"),
                    DBusCallFlags.NONE,
                    2000,
                    null,
                    (obj, res) => {
                        if (!active || gen != generation) {
                            return;
                        }
                        try {
                            var reply = connection.call.end (res);
                            var val = reply.get_child_value (0).get_variant ();
                            apply_single_property (prop_copy, val);
                        } catch (Error e) {
                            // optional property missing
                        }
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
                    if (val.is_of_type (VariantType.STRING)) {
                        item_id = val.get_string ();
                    }
                    break;
                case "Title":
                    if (val.is_of_type (VariantType.STRING)) {
                        item_title = val.get_string ();
                    }
                    break;
                case "Category":
                    if (val.is_of_type (VariantType.STRING)) {
                        item_category = val.get_string ();
                    }
                    break;
                case "Status":
                    if (val.is_of_type (VariantType.STRING)) {
                        item_status = val.get_string ();
                    }
                    break;
                case "IconName":
                    if (val.is_of_type (VariantType.STRING)) {
                        icon_name = val.get_string ();
                    }
                    break;
                case "AttentionIconName":
                    if (val.is_of_type (VariantType.STRING)) {
                        attention_icon_name = val.get_string ();
                    }
                    break;
                case "IconThemePath":
                    if (val.is_of_type (VariantType.STRING)) {
                        icon_theme_path = val.get_string ();
                    }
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
                    if (val.is_of_type (VariantType.STRING)) {
                        x_ayatana_label = val.get_string ();
                    }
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
            if (!val.is_container ()) {
                return;
            }

            var iter = val.iterator ();
            Variant? elem = null;
            while ((elem = iter.next_value ()) != null) {
                if (!elem.is_container () || elem.n_children () < 3) {
                    continue;
                }
                var w_v = elem.get_child_value (0);
                var h_v = elem.get_child_value (1);
                var bytes_v = elem.get_child_value (2);

                if (!w_v.is_of_type (VariantType.INT32) || !h_v.is_of_type (VariantType.INT32)) {
                    continue;
                }

                int32 w = w_v.get_int32 ();
                int32 h = h_v.get_int32 ();
                size_t expected = (size_t) w * (size_t) h * 4;
                if (w <= 0 || h <= 0 || w > 1024 || h > 1024) {
                    continue;
                }

                size_t n_bytes = bytes_v.get_size ();
                if (n_bytes < expected) {
                    continue;
                }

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
                tooltip_title = clean_plain_text (val.get_string ());
                return;
            }

            if (val.is_container () && val.n_children () >= 4) {
                var t_v = val.get_child_value (2);
                var d_v = val.get_child_value (3);
                if (t_v.is_of_type (VariantType.STRING)) {
                    tooltip_title = clean_plain_text (t_v.get_string ());
                }
                if (d_v.is_of_type (VariantType.STRING)) {
                    tooltip_body = clean_plain_text (d_v.get_string ());
                }
            }
        }

        private void finish_refresh () {
            if (!active) {
                return;
            }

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
            update_tooltip ();

            if (ayatana_label != null) {
                string trimmed = x_ayatana_label.strip ();
                ayatana_label.label = trimmed;
                ayatana_label.visible = trimmed != "";
            }
        }

        private string get_display_name () {
            if (item_title != "") {
                return item_title;
            }
            if (tooltip_title != "") {
                return tooltip_title;
            }
            if (item_id != "") {
                return item_id;
            }
            return bus_name;
        }

        private void update_tooltip () {
            if (display_box == null) {
                return;
            }

            string tip = "";
            if (tooltip_title != "" && tooltip_body != "" && tooltip_body != tooltip_title) {
                tip = "%s\n%s".printf (tooltip_title, tooltip_body);
            } else if (tooltip_title != "") {
                tip = tooltip_title;
            } else if (tooltip_body != "") {
                tip = tooltip_body;
            } else if (item_title != "") {
                tip = item_title;
            } else if (item_id != "") {
                tip = item_id;
            }

            display_box.tooltip_text = tip != "" ? tip : null;
        }

        private static bool matches_token (string text, string token) {
            if (text == "" || token == "") {
                return false;
            }
            if (text == token) {
                return true;
            }
            int idx = 0;
            int tlen = token.length;
            int len = text.length;
            while (idx <= len - tlen) {
                int pos = text.index_of (token, idx);
                if (pos < 0) {
                    return false;
                }
                bool left_ok = (pos == 0) || !text[pos - 1].isalnum ();
                int end = pos + tlen;
                bool right_ok = (end == len) || !text[end].isalnum ();
                if (left_ok && right_ok) {
                    return true;
                }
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

            // 1. Antigravity (反重力)
            if (lid.contains ("antigravity") || ltitle.contains ("antigravity") ||
                ltip.contains ("antigravity") || licon.contains ("antigravity") ||
                lpath.contains ("antigravity") || lproc.contains ("antigravity") ||
                ltitle.contains ("反重力") || ltip.contains ("反重力")) {
                return "antigravity-tray-symbolic";
            }

            // 2. Feishu / Lark (飞书)
            if (lid.contains ("feishu") || ltitle.contains ("feishu") ||
                ltip.contains ("feishu") || licon.contains ("feishu") ||
                lpath.contains ("feishu") || lproc.contains ("feishu") ||
                ltitle.contains ("飞书") || ltip.contains ("飞书") ||
                lid.contains ("larksuite") || lproc.contains ("bytedance/lark") ||
                matches_token (lid, "lark") || matches_token (ltitle, "lark") ||
                matches_token (ltip, "lark") || matches_token (licon, "lark")) {
                return "feishu-tray-symbolic";
            }

            // 3. Discord (including Vesktop / ArmCord / WebCord)
            if (lid.contains ("discord") || ltitle.contains ("discord") ||
                ltip.contains ("discord") || licon.contains ("discord") ||
                lpath.contains ("discord") || lproc.contains ("discord") ||
                lid.contains ("vesktop") || lproc.contains ("vesktop") ||
                lid.contains ("armcord") || lproc.contains ("armcord") ||
                lid.contains ("webcord") || lproc.contains ("webcord")) {
                bool unread = (item_status == "NeedsAttention") ||
                    licon.contains ("unread") || licon.contains ("mention") ||
                    licon.contains ("badge") || licon.contains ("alert") ||
                    licon.contains ("notify");
                return unread ? "discord-tray-unread-symbolic" : "discord-tray-symbolic";
            }

            // 4. WeChat (微信)
            if (lid.contains ("wechat") || lid.contains ("weixin") ||
                ltitle.contains ("wechat") || ltitle.contains ("weixin") ||
                ltip.contains ("wechat") || ltip.contains ("weixin") ||
                licon.contains ("wechat") || licon.contains ("weixin") ||
                lpath.contains ("wechat") || lproc.contains ("wechat") ||
                ltitle.contains ("微信") || ltip.contains ("微信")) {
                return "wechat-tray-symbolic";
            }

            // 5. QQ (LinuxQQ / Tencent QQ)
            if (lid.contains ("linuxqq") || lid.contains ("tencent-qq") || lid.contains ("com.qq.qq") ||
                lproc.contains ("linuxqq") || lproc.contains ("/qq/qq") || lproc.contains ("/opt/qq/") ||
                licon.contains ("linuxqq") || licon.contains ("tencent-qq") ||
                matches_token (lid, "qq") || matches_token (ltitle, "qq") ||
                matches_token (ltip, "qq") || matches_token (licon, "qq") ||
                lid.has_prefix ("qq_") || lid.has_prefix ("qq-") || lid.has_prefix ("qq1")) {
                return "qq-tray-symbolic";
            }

            // 6. NetEase UU Remote (网易UU远程 / uuyc)
            if (lid.contains ("uuyc") || ltitle.contains ("uuyc") ||
                ltip.contains ("uuyc") || licon.contains ("uuyc") ||
                lpath.contains ("uuyc") || lproc.contains ("uuyc") ||
                ltitle.contains ("网易uu") || ltip.contains ("网易uu") ||
                ltitle.contains ("uu远程") || ltip.contains ("uu远程")) {
                return "uuyc-tray-symbolic";
            }

            // 7. Steam
            if (matches_token (lid, "steam") || matches_token (ltitle, "steam") ||
                matches_token (ltip, "steam") || matches_token (licon, "steam") ||
                matches_token (lpath, "steam") || matches_token (lproc, "steam") ||
                lproc.contains ("steamwebhelper")) {
                return "steam-tray-symbolic";
            }

            // 8. Lutris
            if (lid.contains ("lutris") || ltitle.contains ("lutris") ||
                ltip.contains ("lutris") || licon.contains ("lutris") ||
                lpath.contains ("lutris") || lproc.contains ("lutris")) {
                return "lutris-tray-symbolic";
            }

            // 9. Oopz
            if (lid.contains ("oopz") || ltitle.contains ("oopz") ||
                ltip.contains ("oopz") || licon.contains ("oopz") ||
                lpath.contains ("oopz") || lproc.contains ("oopz")) {
                return "oopz-tray-symbolic";
            }

            // 10. Sunshine / Zenith
            if (lid.contains ("sunshine") || ltitle.contains ("sunshine") ||
                ltip.contains ("sunshine") || licon.contains ("sunshine") ||
                lpath.contains ("sunshine") || lproc.contains ("sunshine") ||
                lid.contains ("zenith") || ltitle.contains ("zenith") ||
                ltip.contains ("zenith") || licon.contains ("zenith") ||
                lpath.contains ("zenith") || lproc.contains ("zenith")) {
                return "sunshine-tray-symbolic";
            }

            // 11. Pantheon Caffeine
            if (lid.contains ("pantheon-caffeine") || matches_token (lid, "caffeine") ||
                ltitle.contains ("pantheon-caffeine") || matches_token (ltitle, "caffeine") ||
                ltip.contains ("pantheon-caffeine") || matches_token (ltip, "caffeine") ||
                licon.contains ("pantheon-caffeine") || lpath.contains ("caffeine") ||
                lproc.contains ("pantheon-caffeine") ||
                ltitle.contains ("咖啡因") || ltip.contains ("咖啡因")) {
                return "pantheon-caffeine-symbolic";
            }

            // 12. FeiLian / Corplink (飞连)
            if (lid.contains ("corplink") || ltitle.contains ("corplink") ||
                ltip.contains ("corplink") || licon.contains ("corplink") ||
                lpath.contains ("corplink") || lproc.contains ("corplink") ||
                lid.contains ("feilian") || lproc.contains ("feilian") ||
                ltitle.contains ("飞连") || ltip.contains ("飞连")) {
                return "corplink-tray-symbolic";
            }

            // 13. Sunlogin / Awesun (向日葵)
            if (lid.contains ("sunlogin") || ltitle.contains ("sunlogin") ||
                ltip.contains ("sunlogin") || licon.contains ("sunlogin") ||
                lpath.contains ("sunlogin") || lproc.contains ("sunlogin") ||
                lid.contains ("awesun") || ltitle.contains ("awesun") ||
                lproc.contains ("awesun") || ltitle.contains ("向日葵") || ltip.contains ("向日葵")) {
                return "sunlogin-tray-symbolic";
            }

            // 14. Clash / Mihomo / FlClash / Clash Verge
            if (lid.contains ("clash") || ltitle.contains ("clash") ||
                lproc.contains ("clash") || lid.contains ("mihomo") || lproc.contains ("mihomo")) {
                return "clash-tray-symbolic";
            }

            // 15. Telegram
            if (lid.contains ("telegram") || ltitle.contains ("telegram") || lproc.contains ("telegram")) {
                return "telegram-tray-symbolic";
            }

            // 16. Flameshot
            if (lid.contains ("flameshot") || ltitle.contains ("flameshot") || lproc.contains ("flameshot")) {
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

            // Unified monochrome white symbolic override for Antigravity, Feishu, Discord, WeChat, QQ
            string? symbolic_override = TraySettings.get_default ().tray_monochrome_icons
                ? resolve_symbolic_tray_override ()
                : null;
            if (symbolic_override != null) {
                if (UserIconTheme.get_default ().apply_to_image (icon_image, symbolic_override, ICON_PIXEL_SIZE, scale, false, true)) {
                    if (display_box != null) {
                        display_box.add_css_class ("tray-symbolic");
                    }
                    return;
                }
            }

            if (display_box != null) {
                if (is_system_im_slot) {
                    display_box.add_css_class ("tray-symbolic");
                } else {
                    display_box.remove_css_class ("tray-symbolic");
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

            icon_image.set_from_icon_name ("application-x-executable-symbolic");
        }

        private bool try_apply_icon (
            string name,
            Gee.ArrayList<PixmapData> pixmaps,
            int target_px,
            int scale
        ) {
            // 1. Absolute path passed as IconName (common in Electron / WeChat / QQ)
            if (name.has_prefix ("/") && FileUtils.test (name, FileTest.IS_REGULAR)) {
                var paintable = load_paintable_from_file (name, target_px, scale);
                if (paintable != null) {
                    icon_image.set_from_paintable (paintable);
                    return true;
                }
            }

            // 2. Custom IconThemePath lookup (direct files, Gtk.IconTheme, common subdirs)
            if (name != "" && icon_theme_path != "" && FileUtils.test (icon_theme_path, FileTest.IS_DIR)) {
                var paintable = load_from_theme_path (icon_theme_path, name, target_px, scale);
                if (paintable != null) {
                    icon_image.set_from_paintable (paintable);
                    return true;
                }
            }

            // 3. User's GSettings IconTheme (bypassing Wingpanel's hardcoded "elementary")
            //    with fallback to system GTK4 display IconTheme.
            if (name != "") {
                bool is_fcitx = (item_id == "Fcitx" || item_id.ascii_down ().has_prefix ("fcitx"));
                if (UserIconTheme.get_default ().apply_to_image (icon_image, name, ICON_PIXEL_SIZE, scale, is_fcitx, true)) {
                    return true;
                }
            }

            // 4. IconPixmap (ARGB32 network-byte-order buffers used by Electron/Qt/Steam/QQ/WeChat/Discord)
            if (pixmaps.size > 0) {
                var tex = texture_from_pixmaps (pixmaps, target_px);
                if (tex != null) {
                    icon_image.set_from_paintable (tex);
                    return true;
                }
            }

            return false;
        }

        private static Gdk.Paintable? load_from_theme_path (
            string theme_path,
            string icon_name,
            int target_px,
            int scale
        ) {
            string[] exts = { "", ".svg", ".png", ".xpm", ".ico" };

            // 2a. Direct file in theme_path (Electron / Sunshine / Steam temp icon dirs)
            foreach (var ext in exts) {
                string candidate = Path.build_filename (theme_path, icon_name + ext);
                if (FileUtils.test (candidate, FileTest.IS_REGULAR)) {
                    var p = load_paintable_from_file (candidate, target_px, scale);
                    if (p != null) {
                        return p;
                    }
                }
            }

            // 2b. Structured icon theme inside theme_path via isolated Gtk.IconTheme
            var custom_theme = new Gtk.IconTheme ();
            custom_theme.add_search_path (theme_path);
            if (custom_theme.has_icon (icon_name)) {
                return custom_theme.lookup_icon (
                    icon_name,
                    null,
                    ICON_PIXEL_SIZE,
                    scale,
                    Gtk.TextDirection.NONE,
                    Gtk.IconLookupFlags.NONE
                );
            }

            // 2c. Common unstructured subdirectories inside IconThemePath
            string[] subdirs = {
                "hicolor/scalable/apps",
                "hicolor/scalable/status",
                "hicolor/48x48/apps",
                "hicolor/32x32/apps",
                "hicolor/24x24/apps",
                "hicolor/22x22/apps",
                "hicolor/16x16/apps",
                "scalable/apps",
                "scalable/status",
                "apps",
                "status"
            };
            foreach (var sub in subdirs) {
                foreach (var ext in exts) {
                    string candidate = Path.build_filename (theme_path, sub, icon_name + ext);
                    if (FileUtils.test (candidate, FileTest.IS_REGULAR)) {
                        var p = load_paintable_from_file (candidate, target_px, scale);
                        if (p != null) {
                            return p;
                        }
                    }
                }
            }

            return null;
        }

        private static Gdk.Paintable? load_paintable_from_file (string path, int target_px, int scale) {
            if (path.down ().has_suffix (".svg")) {
                var file = File.new_for_path (path);
                return new Gtk.IconPaintable.for_file (file, ICON_PIXEL_SIZE, scale);
            }

            try {
                return Gdk.Texture.from_filename (path);
            } catch (Error e) {
                // Fallback via GdkPixbuf (handles .xpm, .ico, unusual formats)
                try {
                    var pixbuf = new Gdk.Pixbuf.from_file_at_scale (path, target_px, target_px, true);
                    var fmt = pixbuf.has_alpha ? Gdk.MemoryFormat.R8G8B8A8 : Gdk.MemoryFormat.R8G8B8;
                    return new Gdk.MemoryTexture (
                        pixbuf.width,
                        pixbuf.height,
                        fmt,
                        pixbuf.read_pixel_bytes (),
                        pixbuf.rowstride
                    );
                } catch (Error e2) {
                    return null;
                }
            }
        }

        private static Gdk.Texture? texture_from_pixmaps (Gee.ArrayList<PixmapData> pixmaps, int target_px) {
            PixmapData? best = null;
            foreach (var pm in pixmaps) {
                if (best == null) {
                    best = pm;
                    continue;
                }
                bool best_enough = best.width >= target_px;
                bool pm_enough = pm.width >= target_px;
                if (pm_enough && !best_enough) {
                    best = pm;
                } else if (pm_enough && best_enough && pm.width < best.width) {
                    best = pm;
                } else if (!pm_enough && !best_enough && pm.width > best.width) {
                    best = pm;
                }
            }

            if (best == null || best.width <= 0 || best.height <= 0) {
                return null;
            }

            size_t pixel_count = (size_t) best.width * (size_t) best.height;
            uint8[] rgba = new uint8[pixel_count * 4];

            // Convert SNI ARGB32 (network byte order: [A, R, G, B]) -> GDK R8G8B8A8 ([R, G, B, A])
            for (size_t i = 0; i < pixel_count; i++) {
                size_t off = i * 4;
                rgba[off + 0] = best.argb_bytes[off + 1]; // R
                rgba[off + 1] = best.argb_bytes[off + 2]; // G
                rgba[off + 2] = best.argb_bytes[off + 3]; // B
                rgba[off + 3] = best.argb_bytes[off + 0]; // A
            }

            return new Gdk.MemoryTexture (
                best.width,
                best.height,
                Gdk.MemoryFormat.R8G8B8A8,
                new Bytes.take ((owned) rgba),
                best.width * 4
            );
        }

        private static string clean_plain_text (string raw) {
            if (!("<" in raw)) {
                return raw.strip ();
            }
            // Strip simple HTML tags some Qt/Electron apps embed in ToolTip strings
            try {
                var br_re = new Regex ("<br\\s*/?>", RegexCompileFlags.CASELESS);
                string s = br_re.replace (raw, -1, 0, "\n");
                var tag_re = new Regex ("<[^>]+>");
                s = tag_re.replace (s, -1, 0, "");
                return s.strip ();
            } catch (RegexError e) {
                return raw.strip ();
            }
        }
    }
}
