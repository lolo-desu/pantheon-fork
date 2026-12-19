/*
 * Dynamic Wingpanel Top-Bar Style Manager (Light/Dark maximized bar + customizable
 * over-wallpaper background & text/icon color, live-reloaded from settings.conf).
 * Supports both GTK3 (wingpanel 8.0.x) and GTK4 (wingpanel-9).
 * SPDX-License-Identifier: MIT
 */

namespace Tray {
    public class PanelStyleManager : Object {
        private static PanelStyleManager? instance = null;

        private Gtk.CssProvider css_provider;
        private FileMonitor? config_dir_monitor = null;
        private string config_file_path = "";
        private GLib.Settings? iface_settings = null;
        private DBusConnection? system_bus = null;
        private DBusConnection? session_bus = null;
        private uint accounts_sub_id = 0;

        private string idle_bg_mode = "auto";      // auto | transparent | frosted-dark | frosted-light
        private string idle_fg_mode = "auto";      // auto | white | black
        private string max_mode = "auto";          // auto | light | dark
        private string clock_position = "center";  // center | right
        private bool hide_app_icon = false;
        private bool system_is_dark = false;

#if WINGPANEL_GTK3
        private weak Gtk.Box? panel_box = null;
        private Gtk.Widget? clock_bar = null;
        private weak Gtk.Box? right_bar = null;
        private bool right_bar_hooked = false;
        private uint layout_sync_idle_id = 0;
#else
        private weak Gtk.CenterBox? panel_center_box = null;
        private Gtk.Widget? clock_bar = null;
        private Gtk.Widget? right_bar = null;
        private Gtk.Box? right_clock_wrapper = null;
#endif
        private uint clock_retry_id = 0;

        public static PanelStyleManager get_default () {
            if (instance == null) {
                instance = new PanelStyleManager ();
            }
            return instance;
        }

        private PanelStyleManager () {
            css_provider = new Gtk.CssProvider ();
#if WINGPANEL_GTK3
            var screen = Gdk.Screen.get_default ();
            if (screen != null) {
                Gtk.StyleContext.add_provider_for_screen (
                    screen,
                    css_provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_USER + 10
                );
            }
#else
            var display = Gdk.Display.get_default ();
            if (display != null) {
                Gtk.StyleContext.add_provider_for_display (
                    display,
                    css_provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_USER + 10
                );
            }
#endif

            setup_color_scheme_watch ();
            setup_config_watch ();
            reload_and_apply ();
        }

        private void setup_color_scheme_watch () {
            unowned var schema_source = SettingsSchemaSource.get_default ();
            if (schema_source != null) {
                var schema = schema_source.lookup ("org.gnome.desktop.interface", true);
                if (schema != null && schema.has_key ("color-scheme")) {
                    iface_settings = new GLib.Settings ("org.gnome.desktop.interface");
                    iface_settings.changed["color-scheme"].connect (() => {
                        refresh_system_dark_mode ();
                    });
                }
            }

            // Also watch elementary AccountsService PrefersColorScheme (0=default/light, 1=dark)
            Bus.get.begin (BusType.SYSTEM, null, (obj, res) => {
                try {
                    system_bus = Bus.get.end (res);
                    string user_path = "/org/freedesktop/Accounts/User%u".printf ((uint) Posix.getuid ());
                    accounts_sub_id = system_bus.signal_subscribe (
                        "org.freedesktop.Accounts",
                        "org.freedesktop.DBus.Properties",
                        "PropertiesChanged",
                        user_path,
                        "io.elementary.pantheon.AccountsService",
                        DBusSignalFlags.NONE,
                        (conn, sender, path, iface, sig, parameters) => {
                            query_accounts_color_scheme ();
                        }
                    );
                    query_accounts_color_scheme ();
                } catch (Error e) {
                    refresh_system_dark_mode ();
                }
            });

            refresh_system_dark_mode ();
        }

        private void query_accounts_color_scheme () {
            if (system_bus == null) {
                refresh_system_dark_mode ();
                return;
            }
            string user_path = "/org/freedesktop/Accounts/User%u".printf ((uint) Posix.getuid ());
            system_bus.call.begin (
                "org.freedesktop.Accounts",
                user_path,
                "org.freedesktop.DBus.Properties",
                "Get",
                new Variant ("(ss)", "io.elementary.pantheon.AccountsService", "PrefersColorScheme"),
                new VariantType ("(v)"),
                DBusCallFlags.NONE,
                1500,
                null,
                (obj, res) => {
                    bool dark = false;
                    bool got_accounts = false;
                    try {
                        var reply = system_bus.call.end (res);
                        var inner = reply.get_child_value (0).get_variant ();
                        if (inner.is_of_type (VariantType.INT32)) {
                            dark = (inner.get_int32 () == 1);
                            got_accounts = true;
                        } else if (inner.is_of_type (VariantType.UINT32)) {
                            dark = (inner.get_uint32 () == 1);
                            got_accounts = true;
                        }
                    } catch (Error e) {
                        // fallback to gsettings
                    }
                    if (!got_accounts) {
                        dark = read_gsettings_dark ();
                    } else if (read_gsettings_dark ()) {
                        dark = true;
                    }
                    if (dark != system_is_dark) {
                        system_is_dark = dark;
                        sync_gtk_theme_dark_preference (dark);
                        apply_css ();
                    }
                }
            );
        }

        private void sync_gtk_theme_dark_preference (bool dark) {
            if (iface_settings != null) {
                string want = dark ? "prefer-dark" : "default";
                if (iface_settings.get_string ("color-scheme") != want) {
                    iface_settings.set_string ("color-scheme", want);
                }
            }

            string config_home = Environment.get_user_config_dir ();
            string[] ini_paths = {
                Path.build_filename (config_home, "gtk-3.0", "settings.ini"),
                Path.build_filename (config_home, "gtk-4.0", "settings.ini")
            };
            string want_val = dark ? "1" : "0";
            foreach (var p in ini_paths) {
                try {
                    if (!FileUtils.test (p, FileTest.IS_REGULAR)) {
                        continue;
                    }
                    string content = "";
                    if (!FileUtils.get_contents (p, out content)) {
                        continue;
                    }
                    var lines = content.split ("\n");
                    var out_sb = new StringBuilder ();
                    bool replaced = false;
                    bool changed = false;
                    foreach (var raw in lines) {
                        if (raw.strip ().has_prefix ("gtk-application-prefer-dark-theme")) {
                            string newline = "gtk-application-prefer-dark-theme=" + want_val;
                            if (raw.strip () != newline) {
                                changed = true;
                            }
                            out_sb.append (newline).append_c ('\n');
                            replaced = true;
                        } else if (raw != "" || out_sb.len > 0) {
                            out_sb.append (raw).append_c ('\n');
                        }
                    }
                    if (!replaced) {
                        out_sb.append ("gtk-application-prefer-dark-theme=" + want_val + "\n");
                        changed = true;
                    }
                    if (changed) {
                        FileUtils.set_contents (p, out_sb.str.strip () + "\n");
                    }
                } catch (Error e) {
                    // best effort
                }
            }
        }

        private bool read_gsettings_dark () {
            if (iface_settings != null) {
                string cs = iface_settings.get_string ("color-scheme").down ();
                if (cs == "prefer-dark") {
                    return true;
                }
            }
            return false;
        }

        private void refresh_system_dark_mode () {
            bool dark = read_gsettings_dark ();
            if (dark != system_is_dark) {
                system_is_dark = dark;
                sync_gtk_theme_dark_preference (dark);
                apply_css ();
            }
        }

        private void setup_config_watch () {
            string config_dir = Path.build_filename (Environment.get_user_config_dir (), "pantheon-plus");
            config_file_path = Path.build_filename (config_dir, "settings.conf");
            DirUtils.create_with_parents (config_dir, 0755);

            try {
                var dir_file = File.new_for_path (config_dir);
                config_dir_monitor = dir_file.monitor_directory (FileMonitorFlags.WATCH_MOVES, null);
                config_dir_monitor.changed.connect ((file, other_file, event_type) => {
                    bool matches = (file != null && file.get_basename () == "settings.conf") ||
                                   (other_file != null && other_file.get_basename () == "settings.conf");
                    if (matches) {
                        reload_and_apply ();
                    }
                });
            } catch (Error e) {
                // ignore
            }
        }

        private static bool detect_legacy_hide_app_icon () {
            string p = Path.build_filename (Environment.get_user_config_dir (), "gtk-4.0", "gtk.css");
            string content = "";
            try {
                if (!FileUtils.test (p, FileTest.IS_REGULAR) || !FileUtils.get_contents (p, out content)) {
                    return false;
                }
            } catch (Error e) {
                return false;
            }
            string start_m = "/* pantheon-plus:start hide-app-icon */";
            string end_m = "/* pantheon-plus:end hide-app-icon */";
            int s = content.index_of (start_m);
            int e = content.index_of (end_m);
            if (s >= 0 && e > s) {
                string blk = content.substring (s + start_m.length, e - (s + start_m.length));
                return blk.contains ("#app-launcher");
            }
            return content.contains ("#app-launcher\\/entry");
        }

        private void reload_and_apply () {
            string new_idle_bg = "auto";
            string new_idle_fg = "auto";
            string new_max = "auto";
            string new_clock_pos = "center";
            bool has_hide_app_key = false;
            bool new_hide_app = false;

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
                        switch (k) {
                            case "panel_idle_bg_mode":
                                if (v == "auto" || v == "transparent" || v == "frosted-dark" || v == "frosted-light") {
                                    new_idle_bg = v;
                                }
                                break;
                            case "panel_idle_fg_mode":
                                if (v == "auto" || v == "white" || v == "black") {
                                    new_idle_fg = v;
                                }
                                break;
                            case "panel_max_mode":
                                if (v == "auto" || v == "light" || v == "dark") {
                                    new_max = v;
                                }
                                break;
                            case "panel_clock_position":
                                if (v == "center" || v == "right") {
                                    new_clock_pos = v;
                                }
                                break;
                            case "panel_hide_app_icon":
                                has_hide_app_key = true;
                                new_hide_app = (v == "true" || v == "1" || v == "yes" || v == "on");
                                break;
                        }
                    }
                }
            } catch (Error e) {
                // ignore
            }

            if (!has_hide_app_key) {
                new_hide_app = detect_legacy_hide_app_icon ();
            }

            idle_bg_mode = new_idle_bg;
            idle_fg_mode = new_idle_fg;
            max_mode = new_max;
            clock_position = new_clock_pos;
            hide_app_icon = new_hide_app;
            apply_css ();
            apply_clock_position ();
        }

        private static int macos_indicator_rank (string? wname) {
            if (wname == null) {
                return 10;
            }
            if (wname.has_prefix ("ayatana-tray-")) {
                return 10;
            }
            if (wname == "keyboard/entry" || wname.has_prefix ("system-im-")) {
                return 20;
            }
            if (wname == "nightlight/entry") {
                return 30;
            }
            if (wname == "bluetooth/entry") {
                return 40;
            }
            if (wname == "sound/entry") {
                return 50;
            }
            if (wname == "network/entry") {
                return 55;
            }
            if (wname == "power/entry") {
                return 60;
            }
            if (wname == "session/entry" || wname == "control-center/entry" || wname == "quick-settings/entry") {
                return 70;
            }
            if (wname == "messages/entry") {
                return 80;
            }
            return 15;
        }

#if WINGPANEL_GTK3
        private bool locate_panel_clock_containers () {
            if (panel_box != null && clock_bar != null && right_bar != null) {
                return true;
            }
            foreach (unowned Gtk.Window win in Gtk.Window.list_toplevels ()) {
                var found = find_gtk3_panel_box (win);
                if (found != null) {
                    var center_w = found.get_center_widget ();
                    if (center_w != null) {
                        panel_box = found;
                        clock_bar = center_w;
                        // Locate the right IndicatorBar (pack_end child of panel_box)
                        foreach (unowned Gtk.Widget ch in found.get_children ()) {
                            if (ch == center_w) {
                                continue;
                            }
                            Gtk.PackType ptype;
                            bool exp, fill;
                            uint pad;
                            found.query_child_packing (ch, out exp, out fill, out pad, out ptype);
                            if (ptype == Gtk.PackType.END && ch is Gtk.Box) {
                                right_bar = (Gtk.Box) ch;
                                break;
                            }
                        }
                        if (right_bar != null && !right_bar_hooked) {
                            right_bar_hooked = true;
                            right_bar.add.connect ((w) => {
                                schedule_layout_sync ();
                            });
                        }
                        if (right_bar != null) {
                            return true;
                        }
                    }
                }
            }
            return false;
        }

        private void schedule_layout_sync () {
            if (layout_sync_idle_id != 0) {
                return;
            }
            layout_sync_idle_id = Idle.add (() => {
                layout_sync_idle_id = 0;
                apply_clock_position ();
                return Source.REMOVE;
            });
        }

        private static Gtk.CssProvider? nightlight_fix_provider = null;

        private static void normalize_nightlight_entry (Gtk.Widget w) {
            if (w is Gtk.Spinner || w.get_style_context ().has_class ("night-light-icon")) {
                if (nightlight_fix_provider == null) {
                    nightlight_fix_provider = new Gtk.CssProvider ();
                    try {
                        // libnightlight.so draws a 24x24 SVG (19px ink span) via Gtk.Spinner CSS
                        // min-width: 24px. Clamping to 18x18 yields 14.25px optical ink diameter,
                        // matching Bluetooth, Notifications, and the 3 Control Center icons.
                        nightlight_fix_provider.load_from_data (
                            ".night-light-icon { min-width: 18px; min-height: 18px; }",
                            -1
                        );
                    } catch (Error e) {}
                }
                w.get_style_context ().add_provider (
                    nightlight_fix_provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_USER + 1
                );
                w.halign = Gtk.Align.CENTER;
                w.valign = Gtk.Align.CENTER;
                w.set_size_request (18, 18);
            } else if (w is Gtk.Image) {
                var img = (Gtk.Image) w;
                if (img.pixel_size != 16) {
                    img.pixel_size = 16;
                }
            }
            if (w is Gtk.Container) {
                foreach (unowned Gtk.Widget ch in ((Gtk.Container) w).get_children ()) {
                    normalize_nightlight_entry (ch);
                }
            }
        }

        private void normalize_gtk3_right_bar () {
            if (right_bar == null) {
                return;
            }
            var children = new GenericArray<Gtk.Widget> ();
            foreach (unowned Gtk.Widget ch in right_bar.get_children ()) {
                if (ch.name == "nightlight/entry") {
                    normalize_nightlight_entry (ch);
                }
                children.add (ch);
            }

            // Stable sort into macOS right-side order (left -> right):
            // [Tray] -> [IM] -> [Night Light] -> [Bluetooth] -> [Battery] -> [Control Center] -> [Notifications]
            for (int i = 1; i < children.length; i++) {
                var key = children[i];
                int key_rank = macos_indicator_rank (key.name);
                int j = i - 1;
                while (j >= 0 && macos_indicator_rank (children[j].name) > key_rank) {
                    children[j + 1] = children[j];
                    j--;
                }
                children[j + 1] = key;
            }

            for (int i = 0; i < children.length; i++) {
                right_bar.reorder_child (children[i], i);
            }
            apply_gtk3_hide_app_icon ();
        }

        private void apply_gtk3_hide_app_icon () {
            if (panel_box == null) {
                return;
            }
            apply_hide_app_icon_walk (panel_box, false);
        }

        private void apply_hide_app_icon_walk (Gtk.Widget w, bool inside_app_entry) {
            bool is_app = inside_app_entry;
            string? wname = w.name;
            if (wname == "app-launcher/entry" || wname == "applications-menu/entry" || wname == "slingshot/entry") {
                is_app = true;
            }
            if (is_app && w is Gtk.Image) {
                w.no_show_all = hide_app_icon;
                w.visible = !hide_app_icon;
                return;
            }
            if (w is Gtk.Container) {
                foreach (unowned Gtk.Widget ch in ((Gtk.Container) w).get_children ()) {
                    apply_hide_app_icon_walk (ch, is_app);
                }
            }
        }

        private Gtk.Box? find_gtk3_panel_box (Gtk.Widget widget) {
            if (widget is Gtk.Box) {
                var box = (Gtk.Box) widget;
                if (box.orientation == Gtk.Orientation.HORIZONTAL && box.get_center_widget () != null) {
                    return box;
                }
            }
            if (widget is Gtk.Container) {
                foreach (unowned Gtk.Widget child in ((Gtk.Container) widget).get_children ()) {
                    var res = find_gtk3_panel_box (child);
                    if (res != null) {
                        return res;
                    }
                }
            }
            return null;
        }
#else
        private bool locate_panel_clock_containers () {
            if (panel_center_box != null && clock_bar != null && right_bar != null) {
                return true;
            }
            var toplevels = Gtk.Window.get_toplevels ();
            for (uint i = 0; i < toplevels.get_n_items (); i++) {
                var win = toplevels.get_item (i) as Gtk.Widget;
                if (win == null) {
                    continue;
                }
                var cb = find_gtk4_center_box (win);
                if (cb != null && cb.get_center_widget () != null && cb.get_end_widget () != null) {
                    panel_center_box = cb;
                    clock_bar = cb.get_center_widget ();
                    right_bar = cb.get_end_widget ();
                    return true;
                }
            }
            return false;
        }

        private void normalize_gtk4_right_bar () {
            if (right_bar == null || !(right_bar is Gtk.Box)) {
                return;
            }
            var rbox = (Gtk.Box) right_bar;
            var children = new GenericArray<Gtk.Widget> ();
            for (var ch = rbox.get_first_child (); ch != null; ch = ch.get_next_sibling ()) {
                children.add (ch);
            }
            // Stable insertion sort into macOS order
            for (int i = 1; i < children.length; i++) {
                var key = children[i];
                int key_rank = macos_indicator_rank (key.name);
                int j = i - 1;
                while (j >= 0 && macos_indicator_rank (children[j].name) > key_rank) {
                    children[j + 1] = children[j];
                    j--;
                }
                children[j + 1] = key;
            }
            Gtk.Widget? prev = null;
            for (int i = 0; i < children.length; i++) {
                rbox.reorder_child_after (children[i], prev);
                prev = children[i];
            }
        }

        private Gtk.CenterBox? find_gtk4_center_box (Gtk.Widget widget) {
            if (widget is Gtk.CenterBox) {
                return (Gtk.CenterBox) widget;
            }
            for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
                var res = find_gtk4_center_box (child);
                if (res != null) {
                    return res;
                }
            }
            return null;
        }
#endif

        private void apply_clock_position () {
            if (!locate_panel_clock_containers ()) {
                if (clock_retry_id == 0) {
                    clock_retry_id = Timeout.add (250, () => {
                        clock_retry_id = 0;
                        if (locate_panel_clock_containers ()) {
                            apply_clock_position ();
                        }
                        return Source.REMOVE;
                    });
                }
                return;
            }

            bool want_right = (clock_position == "right");
#if WINGPANEL_GTK3
            if (panel_box == null || clock_bar == null || right_bar == null) {
                return;
            }

            normalize_gtk3_right_bar ();

            if (want_right) {
                if (panel_box.get_center_widget () == clock_bar) {
                    panel_box.set_center_widget (null);
                }
                if (clock_bar.get_parent () != panel_box) {
                    panel_box.pack_end (clock_bar, false, false, 0);
                }
                // macOS order from right to left (GTK3 pack_end index 0 = absolute far right):
                //   0: clock_bar (Date & Time — macOS far-right anchor)
                //   1: right_bar ([Tray] [IM] [Night Light] [BT] [Battery] [Control Center] [Notifications])
                panel_box.reorder_child (clock_bar, 0);
                panel_box.reorder_child (right_bar, 1);
                clock_bar.show ();
            } else {
                if (panel_box.get_center_widget () != clock_bar) {
                    if (clock_bar.get_parent () == panel_box) {
                        panel_box.remove (clock_bar);
                    }
                    panel_box.set_center_widget (clock_bar);
                    clock_bar.show ();
                }
            }
#else
            if (panel_center_box == null || clock_bar == null || right_bar == null) {
                return;
            }
            normalize_gtk4_right_bar ();

            if (want_right) {
                if (right_clock_wrapper == null) {
                    right_clock_wrapper = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
                }
                if (right_bar.get_parent () == right_clock_wrapper) {
                    right_clock_wrapper.remove (right_bar);
                }
                if (clock_bar.get_parent () == right_clock_wrapper) {
                    right_clock_wrapper.remove (clock_bar);
                }
                if (panel_center_box.get_center_widget () == clock_bar) {
                    panel_center_box.set_center_widget (null);
                }
                if (panel_center_box.get_end_widget () == right_bar) {
                    panel_center_box.set_end_widget (null);
                }
                // macOS left -> right: [right_bar (...Control Center, Notifications)] -> [clock_bar (far right)]
                right_clock_wrapper.append (right_bar);
                right_clock_wrapper.append (clock_bar);
                panel_center_box.set_end_widget (right_clock_wrapper);
            } else {
                if (right_clock_wrapper != null) {
                    if (right_bar.get_parent () == right_clock_wrapper) {
                        right_clock_wrapper.remove (right_bar);
                    }
                    if (clock_bar.get_parent () == right_clock_wrapper) {
                        right_clock_wrapper.remove (clock_bar);
                    }
                }
                panel_center_box.set_center_widget (clock_bar);
                panel_center_box.set_end_widget (right_bar);
            }
#endif
        }

        private void sync_gala_wingpanel_blur (bool active) {
            if (session_bus != null) {
                call_set_wingpanel_blur (session_bus, active);
                return;
            }
            Bus.get.begin (BusType.SESSION, null, (obj, res) => {
                try {
                    session_bus = Bus.get.end (res);
                    call_set_wingpanel_blur (session_bus, active);
                } catch (Error e) {
                    // best effort
                }
            });
        }

        private void call_set_wingpanel_blur (DBusConnection bus, bool active) {
            bus.call.begin (
                "org.pantheon.gala",
                "/org/pantheon/gala/DesktopInterface",
                "org.pantheon.gala.DesktopIntegration",
                "SetWingpanelBlur",
                new Variant ("(b)", active),
                null,
                DBusCallFlags.NONE,
                1500,
                null,
                (obj, res) => {
                    try {
                        bus.call.end (res);
                    } catch (Error e) {
                        // Ignore on older Gala builds without SetWingpanelBlur
                    }
                }
            );
        }

        private void apply_css () {
            bool max_is_light = (max_mode == "light") || (max_mode == "auto" && !system_is_dark);
            sync_gala_wingpanel_blur (idle_bg_mode != "transparent");

            var sb = new StringBuilder ();

            // Base geometry: zero bottom margin & zero bottom border in all states so
            // Wingpanel height stays locked at constant 32px (= 40.0 physical px @ 1.25x)
            // without strut inflation or a bevel gap above maximized windows.
            sb.append ("""
panel,
panel > box,
panel.translucent,
panel.translucent > box {
    margin-top: 0;
    margin-bottom: 0;
    border-bottom: none;
    border-radius: 0;
}
.night-light-icon,
#nightlight\/entry .night-light-icon,
#nightlight\/entry spinner {
    min-width: 18px;
    min-height: 18px;
}
""");
#if !WINGPANEL_GTK3
            sb.append ("""
panel #nightlight\/entry image {
    -gtk-icon-size: 16px;
}
""");
#endif
            if (hide_app_icon) {
#if WINGPANEL_GTK3
                sb.append ("""
panel #app-launcher\/entry .composited-indicator {
    padding-left: 10px;
}
panel #app-launcher\/entry .composited-indicator image + label {
    padding-left: 0;
}
""");
#else
                sb.append ("""
panel #app-launcher\/entry > revealer.composited-indicator {
    padding-left: 10px;
}
panel #app-launcher\/entry > revealer.composited-indicator > grid > image {
    -gtk-icon-size: 1px;
    min-width: 0;
    min-height: 0;
    margin: 0;
    margin-left: -1px;
    padding: 0;
    opacity: 0;
}
panel #app-launcher\/entry > revealer.composited-indicator > grid > image + label {
    padding-left: 0;
}
""");
#endif
            }

            // Wingpanel indicator popover & arrow crisp continuous outline (fixes missing/faint arrow stroke)
            if (system_is_dark) {
#if WINGPANEL_GTK3
                sb.append ("""
popover,
popover.background {
    border: 1px solid rgba(0, 0, 0, 0.80);
    background-clip: padding-box;
    box-shadow: 0 4px 14px rgba(0, 0, 0, 0.48), 0 1px 3px rgba(0, 0, 0, 0.40);
}
""");
#else
                sb.append ("""
popover.background.wingpanel-popover > contents,
popover.background.wingpanel-popover > arrow {
    border: 1px solid rgba(0, 0, 0, 0.80);
}
""");
#endif
            } else {
#if WINGPANEL_GTK3
                sb.append ("""
popover,
popover.background {
    border: 1px solid rgba(0, 0, 0, 0.34);
    background-clip: padding-box;
    box-shadow: 0 4px 12px rgba(0, 0, 0, 0.16), 0 1px 3px rgba(0, 0, 0, 0.12);
}
""");
#else
                sb.append ("""
popover.background.wingpanel-popover > contents,
popover.background.wingpanel-popover > arrow {
    border: 1px solid rgba(0, 0, 0, 0.30);
}
""");
#endif
            }

            // 1. Idle / over-wallpaper background (paired with Gala BLUR_RADIUS=32 frosted blur,
            // matching elementary Dock's crisp black outer rim + inner specular highlight)
            if (idle_bg_mode == "transparent") {
                sb.append ("""
panel:not(.maximized),
panel:not(.maximized) > box,
panel.translucent:not(.maximized) > box,
panel.translucent.color-dark:not(.maximized) > box,
panel.translucent.color-light:not(.maximized) > box {
    background-color: transparent;
    background-image: none;
    border-bottom: none;
    box-shadow: none;
}
""");
            } else if (idle_bg_mode == "frosted-dark") {
                sb.append ("""
panel:not(.maximized) {
    background-color: transparent;
    background-image: none;
    border-bottom: none;
    box-shadow: none;
}
panel:not(.maximized) > box,
panel.translucent:not(.maximized) > box,
panel.translucent.color-dark:not(.maximized) > box,
panel.translucent.color-light:not(.maximized) > box {
    background-color: transparent;
    background-image: linear-gradient(to bottom, rgba(28, 28, 32, 0.62), rgba(18, 18, 22, 0.56));
    border-bottom: none;
    box-shadow: inset 0 -1px 0 0 rgba(0, 0, 0, 0.72), inset 0 -2px 0 0 rgba(255, 255, 255, 0.16);
}
""");
            } else if (idle_bg_mode == "frosted-light") {
                sb.append ("""
panel:not(.maximized) {
    background-color: transparent;
    background-image: none;
    border-bottom: none;
    box-shadow: none;
}
panel:not(.maximized) > box,
panel.translucent:not(.maximized) > box,
panel.translucent.color-dark:not(.maximized) > box,
panel.translucent.color-light:not(.maximized) > box {
    background-color: transparent;
    background-image: linear-gradient(to bottom, rgba(248, 248, 250, 0.66), rgba(240, 240, 244, 0.60));
    border-bottom: none;
    box-shadow: inset 0 -1px 0 0 rgba(0, 0, 0, 0.34), inset 0 -2px 0 0 rgba(255, 255, 255, 0.45);
}
""");
            } else {
                // "auto": frosted glass matching Dock, adapting to wallpaper luminance
                sb.append ("""
panel:not(.maximized) {
    background-color: transparent;
    background-image: none;
    border-bottom: none;
    box-shadow: none;
}
panel:not(.maximized) > box,
panel.translucent.color-dark:not(.maximized) > box {
    background-color: transparent;
    background-image: linear-gradient(to bottom, rgba(26, 26, 30, 0.60), rgba(18, 18, 22, 0.54));
    border-bottom: none;
    box-shadow: inset 0 -1px 0 0 rgba(0, 0, 0, 0.72), inset 0 -2px 0 0 rgba(255, 255, 255, 0.16);
}
panel.color-light:not(.maximized) > box,
panel.translucent.color-light:not(.maximized) > box {
    background-color: transparent;
    background-image: linear-gradient(to bottom, rgba(248, 248, 250, 0.66), rgba(240, 240, 244, 0.60));
    border-bottom: none;
    box-shadow: inset 0 -1px 0 0 rgba(0, 0, 0, 0.34), inset 0 -2px 0 0 rgba(255, 255, 255, 0.45);
}
""");
            }

            // 2. Idle / over-wallpaper text & icon foreground
            // GTK4 (wingpanel-9 on Wayland) uses revealer.composited-indicator + CSS filter: drop-shadow(),
            // while GTK3 (wingpanel 8.0.x on X11) uses .composited-indicator + -gtk-icon-shadow.
            if (idle_fg_mode == "white") {
#if WINGPANEL_GTK3
                sb.append ("""
panel:not(.maximized) .composited-indicator,
panel.color-light:not(.maximized) .composited-indicator,
panel.translucent.color-light:not(.maximized) .composited-indicator,
panel.color-dark:not(.maximized) .composited-indicator,
panel.translucent.color-dark:not(.maximized) .composited-indicator {
    color: #ffffff;
    text-shadow: 0 0 2px rgba(0, 0, 0, 0.45), 0 1px 2px rgba(0, 0, 0, 0.70);
}
panel:not(.maximized) .composited-indicator image,
panel:not(.maximized) .composited-indicator spinner,
panel.color-light:not(.maximized) .composited-indicator image,
panel.color-light:not(.maximized) .composited-indicator spinner,
panel.translucent.color-light:not(.maximized) .composited-indicator image,
panel.translucent.color-light:not(.maximized) .composited-indicator spinner {
    -gtk-icon-shadow: 0 0 2px rgba(0, 0, 0, 0.45), 0 1px 2px rgba(0, 0, 0, 0.70);
}
""");
#else
                sb.append ("""
panel:not(.maximized) revealer.composited-indicator,
panel:not(.maximized) .composited-indicator,
panel.color-light:not(.maximized) revealer.composited-indicator,
panel.translucent.color-light:not(.maximized) revealer.composited-indicator {
    color: #ffffff;
    text-shadow: 0 0 2px rgba(0, 0, 0, 0.45), 0 1px 2px rgba(0, 0, 0, 0.70);
}
panel:not(.maximized) revealer.composited-indicator image,
panel:not(.maximized) revealer.composited-indicator spinner,
panel.color-light:not(.maximized) revealer.composited-indicator image,
panel.color-light:not(.maximized) revealer.composited-indicator spinner,
panel.translucent.color-light:not(.maximized) revealer.composited-indicator image,
panel.translucent.color-light:not(.maximized) revealer.composited-indicator spinner {
    -gtk-icon-shadow: none;
    filter: drop-shadow(0 0 1.5px rgba(0, 0, 0, 0.45)) drop-shadow(0 1px 2px rgba(0, 0, 0, 0.70));
}
""");
#endif
            } else if (idle_fg_mode == "black") {
#if WINGPANEL_GTK3
                sb.append ("""
panel:not(.maximized) .composited-indicator,
panel.color-dark:not(.maximized) .composited-indicator,
panel.translucent.color-dark:not(.maximized) .composited-indicator,
panel.color-light:not(.maximized) .composited-indicator,
panel.translucent.color-light:not(.maximized) .composited-indicator {
    color: #141416;
    text-shadow: 0 1px 1px rgba(255, 255, 255, 0.45);
}
panel:not(.maximized) .composited-indicator image,
panel:not(.maximized) .composited-indicator spinner,
panel.color-dark:not(.maximized) .composited-indicator image,
panel.color-dark:not(.maximized) .composited-indicator spinner,
panel.translucent.color-dark:not(.maximized) .composited-indicator image,
panel.translucent.color-dark:not(.maximized) .composited-indicator spinner {
    -gtk-icon-shadow: 0 1px 1px rgba(255, 255, 255, 0.35);
}
""");
#else
                sb.append ("""
panel:not(.maximized) revealer.composited-indicator,
panel:not(.maximized) .composited-indicator,
panel.color-dark:not(.maximized) revealer.composited-indicator,
panel.translucent.color-dark:not(.maximized) revealer.composited-indicator {
    color: #141416;
    text-shadow: 0 1px 1px rgba(255, 255, 255, 0.45);
}
panel:not(.maximized) revealer.composited-indicator image,
panel:not(.maximized) revealer.composited-indicator spinner,
panel.color-dark:not(.maximized) revealer.composited-indicator image,
panel.color-dark:not(.maximized) revealer.composited-indicator spinner,
panel.translucent.color-dark:not(.maximized) revealer.composited-indicator image,
panel.translucent.color-dark:not(.maximized) revealer.composited-indicator spinner {
    -gtk-icon-shadow: none;
    filter: drop-shadow(0 1px 1px rgba(255, 255, 255, 0.35));
}
""");
#endif
            } else {
                // "auto": crisp white on dark wallpaper, crisp black on light wallpaper
#if WINGPANEL_GTK3
                sb.append ("""
panel.color-light:not(.maximized) .composited-indicator,
panel.translucent.color-light:not(.maximized) .composited-indicator {
    color: #141416;
    text-shadow: 0 1px 1px rgba(255, 255, 255, 0.45);
}
panel.color-light:not(.maximized) .composited-indicator image,
panel.translucent.color-light:not(.maximized) .composited-indicator image {
    -gtk-icon-shadow: 0 1px 1px rgba(255, 255, 255, 0.35);
}
""");
#else
                sb.append ("""
panel.color-light:not(.maximized) revealer.composited-indicator,
panel.translucent.color-light:not(.maximized) revealer.composited-indicator {
    color: #141416;
    text-shadow: 0 1px 1px rgba(255, 255, 255, 0.45);
}
panel.color-light:not(.maximized) revealer.composited-indicator image,
panel.color-light:not(.maximized) revealer.composited-indicator spinner,
panel.translucent.color-light:not(.maximized) revealer.composited-indicator image,
panel.translucent.color-light:not(.maximized) revealer.composited-indicator spinner {
    -gtk-icon-shadow: none;
    filter: drop-shadow(0 1px 1px rgba(255, 255, 255, 0.35));
}
""");
#endif
            }

            // 3. Maximized panel style (Light mode: off-white #f3f3f3 + black text/icons; Dark mode: #18181a + white)
            // Keep border-bottom: none on both `panel.maximized` and `panel.maximized > box` so the
            // maximized top bar sits flush with the window top edge at exact 32px height (0px bevel gap).
            if (max_is_light) {
#if WINGPANEL_GTK3
                sb.append ("""
panel.maximized {
    background-color: #f3f3f3;
    background-image: none;
    border-bottom: none;
    box-shadow: none;
}
panel.maximized > box {
    background-color: #f3f3f3;
    background-image: none;
    border-bottom: none;
    box-shadow: inset 0 -1px 0 0 rgba(0, 0, 0, 0.08);
}
panel.maximized .composited-indicator,
panel.maximized.color-dark .composited-indicator,
panel.maximized.color-light .composited-indicator {
    color: #1c1c1e;
    text-shadow: none;
}
panel.maximized .composited-indicator image,
panel.maximized .composited-indicator spinner,
panel.maximized.color-dark .composited-indicator image,
panel.maximized.color-light .composited-indicator image {
    -gtk-icon-shadow: none;
}
""");
#else
                sb.append ("""
panel.maximized {
    background-color: #f3f3f3;
    background-image: none;
    border-bottom: none;
    box-shadow: none;
}
panel.maximized > box {
    background-color: #f3f3f3;
    background-image: none;
    border-bottom: none;
    box-shadow: inset 0 -1px 0 0 rgba(0, 0, 0, 0.08);
}
panel.maximized revealer.composited-indicator,
panel.maximized .composited-indicator,
panel.maximized.color-dark revealer.composited-indicator,
panel.maximized.color-light revealer.composited-indicator {
    color: #1c1c1e;
    text-shadow: none;
}
panel.maximized revealer.composited-indicator image,
panel.maximized revealer.composited-indicator spinner,
panel.maximized.color-dark revealer.composited-indicator image,
panel.maximized.color-light revealer.composited-indicator image {
    -gtk-icon-shadow: none;
    filter: none;
}
""");
#endif
            } else {
#if WINGPANEL_GTK3
                sb.append ("""
panel.maximized,
panel.maximized > box {
    background-color: #18181a;
    background-image: none;
    border-bottom: none;
    box-shadow: none;
}
panel.maximized .composited-indicator,
panel.maximized.color-dark .composited-indicator,
panel.maximized.color-light .composited-indicator {
    color: #ffffff;
    text-shadow: none;
}
panel.maximized .composited-indicator image,
panel.maximized .composited-indicator spinner {
    -gtk-icon-shadow: none;
}
""");
#else
                sb.append ("""
panel.maximized,
panel.maximized > box {
    background-color: #18181a;
    background-image: none;
    border-bottom: none;
    box-shadow: none;
}
panel.maximized revealer.composited-indicator,
panel.maximized .composited-indicator,
panel.maximized.color-dark revealer.composited-indicator,
panel.maximized.color-light revealer.composited-indicator {
    color: #ffffff;
    text-shadow: none;
}
panel.maximized revealer.composited-indicator image,
panel.maximized revealer.composited-indicator spinner {
    -gtk-icon-shadow: none;
    filter: none;
}
""");
#endif
            }

#if WINGPANEL_GTK3
            try {
                css_provider.load_from_data (sb.str, -1);
            } catch (Error e) {
                warning ("wingpanel-tray: failed to apply panel CSS: %s", e.message);
            }
#else
            css_provider.load_from_string (sb.str);
#endif
        }
    }
}
