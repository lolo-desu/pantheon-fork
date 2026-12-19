/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Gala 8.6.2 (Mutter 51) compositor-native Snipaste-grade GPU freeze screenshot plugin.
 */

namespace GalaSnip {

    public class Plugin : Gala.Plugin {
        private unowned Gala.WindowManager? wm = null;
        private DBusService? dbus_service = null;
        private OverlaySession? active_session = null;

        private GLib.Settings? elem_color_settings = null;
        private GLib.Settings? gnome_iface_settings = null;
        private ulong style_notify_id = 0;
        private ulong accent_notify_id = 0;
        private bool dark_mode = true;
        private PantheonPlus.AccentPalette accent = PantheonPlus.AccentPalette.for_name ("blueberry");

        public override void initialize (Gala.WindowManager wm) {
            unowned string? session_type = Environment.get_variable ("GALA_SESSION_TYPE");
            if (session_type == "greeter" || session_type == "installer") {
                message ("gala-snip: skipping initialization in %s session", session_type);
                return;
            }

            this.wm = wm;
            init_color_scheme_watchers ();

            dbus_service = new DBusService (
                on_dbus_start,
                on_dbus_cancel,
                on_dbus_is_active
            );
            dbus_service.start ();

            message ("gala-snip: initialized compositor-native GPU freeze plugin (dark_mode=%s)",
                dark_mode ? "true" : "false");
        }

        public override void destroy () {
            if (active_session != null) {
                active_session.close ();
                active_session = null;
            }

            if (dbus_service != null) {
                dbus_service.stop ();
                dbus_service = null;
            }

            if (style_notify_id != 0) {
                unowned var style_mgr = Gala.Drawing.StyleManager.get_instance ();
                if (SignalHandler.is_connected (style_mgr, style_notify_id)) {
                    style_mgr.disconnect (style_notify_id);
                }
                style_notify_id = 0;
            }
            if (accent_notify_id != 0) {
                unowned var style_mgr = Gala.Drawing.StyleManager.get_instance ();
                if (SignalHandler.is_connected (style_mgr, accent_notify_id)) {
                    style_mgr.disconnect (accent_notify_id);
                }
                accent_notify_id = 0;
            }
            elem_color_settings = null;
            gnome_iface_settings = null;
            wm = null;
        }

        private bool on_dbus_start () {
            if (wm == null) {
                return false;
            }
            if (active_session != null && active_session.is_active) {
                // Already active: keep existing session intact without double-grabbing
                return true;
            }

            var session = new OverlaySession (wm, dark_mode, accent);
            session.closed.connect (() => {
                if (active_session == session) {
                    active_session = null;
                }
            });

            active_session = session;
            if (!session.start ()) {
                if (active_session == session) {
                    active_session = null;
                }
                return false;
            }
            return true;
        }

        private void on_dbus_cancel () {
            if (active_session != null) {
                active_session.close ();
                active_session = null;
            }
        }

        private bool on_dbus_is_active () {
            return active_session != null && active_session.is_active;
        }

        private void init_color_scheme_watchers () {
            unowned var schema_source = SettingsSchemaSource.get_default ();
            if (schema_source != null) {
                var elem_schema = schema_source.lookup ("io.elementary.settings-daemon.prefers-color-scheme", true);
                if (elem_schema != null && elem_schema.has_key ("color-scheme")) {
                    elem_color_settings = new GLib.Settings ("io.elementary.settings-daemon.prefers-color-scheme");
                    elem_color_settings.changed["color-scheme"].connect (refresh_color_scheme);
                }

                var gnome_schema = schema_source.lookup ("org.gnome.desktop.interface", true);
                if (gnome_schema != null && (gnome_schema.has_key ("color-scheme") || gnome_schema.has_key ("gtk-theme") || gnome_schema.has_key ("accent-color"))) {
                    gnome_iface_settings = new GLib.Settings ("org.gnome.desktop.interface");
                    if (gnome_schema.has_key ("color-scheme")) {
                        gnome_iface_settings.changed["color-scheme"].connect (refresh_color_scheme);
                    }
                    if (gnome_schema.has_key ("gtk-theme")) {
                        gnome_iface_settings.changed["gtk-theme"].connect (refresh_accent_color);
                    }
                    if (gnome_schema.has_key ("accent-color")) {
                        gnome_iface_settings.changed["accent-color"].connect (refresh_accent_color);
                    }
                }
            }

            unowned var style_mgr = Gala.Drawing.StyleManager.get_instance ();
            style_notify_id = style_mgr.notify["prefers-color-scheme"].connect (refresh_color_scheme);
            accent_notify_id = style_mgr.notify["theme-accent-color"].connect (refresh_accent_color);
            refresh_color_scheme ();
            refresh_accent_color ();
        }

        private bool detect_dark_mode () {
            if (elem_color_settings != null) {
                string val = elem_color_settings.get_string ("color-scheme");
                if (val == "prefer-dark") {
                    return true;
                }
                if (val == "prefer-light") {
                    return false;
                }
            }
            if (gnome_iface_settings != null) {
                string val = gnome_iface_settings.get_string ("color-scheme");
                if (val == "prefer-dark") {
                    return true;
                }
                if (val == "prefer-light") {
                    return false;
                }
            }
            return Gala.Drawing.StyleManager.get_instance ().prefers_color_scheme == Gala.Drawing.StyleManager.ColorScheme.DARK;
        }

        private void refresh_color_scheme () {
            bool dark = detect_dark_mode ();
            if (dark_mode != dark) {
                dark_mode = dark;
                if (active_session != null && active_session.is_active) {
                    active_session.set_dark_mode (dark);
                }
            }
        }

        private void refresh_accent_color () {
            var ac = Gala.Drawing.StyleManager.get_instance ().theme_accent_color;
            var pal = PantheonPlus.AccentPalette.resolve_from_settings (
                gnome_iface_settings,
                ac.red, ac.green, ac.blue
            );
            if (accent.c500 != pal.c500 || accent.c300 != pal.c300 || accent.c700 != pal.c700 || accent.c900 != pal.c900) {
                accent = pal;
                if (active_session != null && active_session.is_active) {
                    active_session.set_accent (pal);
                }
            }
        }
    }
}

public Gala.PluginInfo register_plugin () {
    return Gala.PluginInfo () {
        name = "Pantheon Snip",
        author = "Milo / Pantheon Tools",
        plugin_type = typeof (GalaSnip.Plugin),
        provides = Gala.PluginFunction.ADDITION,
        load_priority = Gala.LoadPriority.DEFERRED
    };
}
