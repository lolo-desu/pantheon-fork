/*
 * Copyright (C) 2026 Milo / Pantheon Plus
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace PantheonLauncher {

    private const string DBUS_NAME = "org.pantheon.Launcher";
    private const string DBUS_PATH = "/org/pantheon/Launcher";

    private const string LAUNCHER_CSS = """
/* Transparent fixed-size outer shell window — zero compositor frame, zero vertical jump */
window.launcher-window,
window.launcher-window.background,
window.launcher-window.csd,
window.launcher-window.solid-csd {
    background: transparent;
    background-color: transparent;
    background-image: none;
    border: none;
    box-shadow: none;
    outline: none;
}

window.launcher-window > decoration {
    background: transparent;
    border: none;
    box-shadow: none;
}

.launcher-canvas {
    background: transparent;
    background-color: transparent;
    background-image: none;
    border: none;
    box-shadow: none;
}

/* Authentic elementary OS 8 popover/CSD card surface using @ semantic tokens */
.launcher-card {
    background-color: @bg_color;
    background-clip: padding-box;
    color: @fg_color;
    border-radius: 10px;
    border: 1px solid @borders;
    box-shadow:
        inset 0 -1px 0 0 alpha(@highlight_color, 0.2),
        inset 0 1px 0 0 alpha(@highlight_color, 0.3),
        inset 1px 0 0 0 alpha(@highlight_color, 0.07),
        inset -1px 0 0 0 alpha(@highlight_color, 0.07),
        0 2px 4px 2px rgba(0, 0, 0, 0.10),
        0 10px 14px -4px rgba(0, 0, 0, 0.32),
        0 4px 8px 1px rgba(0, 0, 0, 0.14);
}

.launcher-card-clip {
    background-color: transparent;
    border-radius: 9px;
}

/* Header area holding native elementary Gtk.SearchEntry */
.launcher-search-area {
    padding: 12px 12px 10px 12px;
    background-color: transparent;
}

entry.launcher-search-entry {
    font-size: 1.15em;
    min-height: 38px;
}

/* Authentic elementary embossed hairline between search bar and list */
separator.launcher-top-sep {
    min-height: 0;
    margin: 0;
    padding: 0;
    background: none;
    border-top: 1px solid @menu_separator;
    border-bottom: 1px solid @menu_separator_shadow;
}

scrolledwindow.launcher-scroll {
    background-color: transparent;
}

.launcher-list {
    padding: 0;
    background-color: transparent;
}

separator.launcher-row-sep {
    min-height: 1px;
    margin: 0;
    padding: 0;
    border: none;
    background-color: alpha(@fg_color, 0.06);
}

separator.launcher-row-sep.hidden-sep {
    opacity: 0;
}

/* Full-bleed edge-to-edge elementary rows with instant (0ms) feedback */
.launcher-row {
    min-height: 34px;
    padding: 7px 14px;
    margin: 0;
    border: none;
    border-radius: 0;
    box-shadow: none;
    background-color: transparent;
    color: @fg_color;
}

.launcher-row:hover:not(.selected):not(.launcher-notice-row) {
    background-color: alpha(@fg_color, 0.05);
}

.launcher-row.selected {
    background-color: alpha(@accent_color, 0.16);
    color: @fg_color;
    border: none;
    box-shadow: none;
}

window.launcher-window.launcher-dark .launcher-row.selected {
    background-color: alpha(@accent_color, 0.28);
    color: @fg_color;
    border: none;
    box-shadow: none;
}

.launcher-cat-icon {
    color: alpha(@fg_color, 0.72);
}

.launcher-row-title {
    font-size: 1em;
    font-weight: 500;
    color: @fg_color;
}

.launcher-row-desc {
    font-size: 0.85em;
    font-weight: 400;
    color: @fg_color;
    opacity: 0.68;
}

/* Subtle hover/selected-only context trigger (revealed only when context options exist) */
button.flat.image-button.launcher-ctx-btn {
    min-width: 26px;
    min-height: 26px;
    padding: 0;
    border-radius: 4px;
    border: none;
    background: transparent;
    -gtk-icon-size: 16px;
    opacity: 0;
    color: alpha(@fg_color, 0.62);
}

.launcher-row:hover button.flat.image-button.launcher-ctx-btn,
.launcher-row.selected button.flat.image-button.launcher-ctx-btn {
    opacity: 0.72;
}

button.flat.image-button.launcher-ctx-btn:hover {
    opacity: 1.0;
    background-color: alpha(@fg_color, 0.08);
    color: @fg_color;
}

/* Uniform quiet elementary tactile keycap shortcut labels */
.launcher-shortcut-label {
    font-size: 0.8em;
    font-weight: 400;
    font-feature-settings: "tnum";
    padding: 2px 6px;
    border-radius: 3px;
    color: alpha(@fg_color, 0.70);
    background-color: alpha(@fg_color, 0.07);
    box-shadow: inset 0 -1px 0 0 alpha(@fg_color, 0.14);
}

/* Context action popover styled natively by elementary stylesheet */
popover.launcher-context-popover > contents {
    padding: 4px;
}

.launcher-context-box {
    min-width: 170px;
}

button.launcher-context-item {
    padding: 6px 10px;
    border-radius: 4px;
    font-weight: 400;
}

button.launcher-context-item:hover {
    background-color: alpha(@accent_color, 0.16);
}

window.launcher-window.launcher-dark button.launcher-context-item:hover {
    background-color: alpha(@accent_color, 0.28);
}
""";

    [DBus (name = "org.pantheon.Launcher")]
    public class LauncherDBusService : GLib.Object {
        private unowned LauncherApp app;

        public LauncherDBusService (LauncherApp app) {
            this.app = app;
        }

        public void toggle () throws DBusError, IOError {
            app.handle_toggle ();
        }

        public void show () throws DBusError, IOError {
            app.handle_show (null);
        }

        public void hide () throws DBusError, IOError {
            app.handle_hide ();
        }

        public bool is_visible () throws DBusError, IOError {
            return app.is_window_visible ();
        }

        public void reload_config () throws DBusError, IOError {
            app.handle_reload_config ();
        }
    }

    public class LauncherApp : Gtk.Application {
        private bool daemon_mode = false;
        private bool keep_open = false;
        private string? initial_query = null;
        private string? theme_override = null;

        private Config config;
        private LauncherService service;
        private PopShellFallbackBridge? fallback_bridge = null;
        private uint service_start_fallback_id = 0;
        private LauncherWindow? win = null;
        private bool css_loaded = false;
        private bool prefer_dark = false;
        private GenericArray<GLib.Settings> theme_watchers = new GenericArray<GLib.Settings> ();

        private uint bus_owner_id = 0;
        private uint dbus_reg_id = 0;
        private LauncherDBusService? dbus_service = null;

        public LauncherApp (
            bool daemon_mode,
            bool keep_open,
            string? initial_query,
            string? theme_override
        ) {
            Object (
                application_id: "io.elementary.pantheon.launcher",
                flags: ApplicationFlags.NON_UNIQUE
            );
            this.daemon_mode = daemon_mode;
            this.keep_open = keep_open;
            this.initial_query = initial_query;
            this.theme_override = theme_override;

            this.config = new Config ();
            this.service = new LauncherService (config.max_results);
        }

        protected override void startup () {
            base.startup ();

            load_theme_and_css ();

            if (daemon_mode) {
                hold ();
                register_dbus ();

                // Claim com.System76.PopShell (ALLOW_REPLACEMENT, no REPLACE) before spawning
                // pop-launcher so open windows work immediately via Gala DesktopIntegration
                // even before Gala reloads libpop-shell.so.
                fallback_bridge = new PopShellFallbackBridge ();
                fallback_bridge.settled.connect ((acquired) => {
                    if (service_start_fallback_id != 0) {
                        Source.remove (service_start_fallback_id);
                        service_start_fallback_id = 0;
                    }
                    service.start ();
                });
                fallback_bridge.start ();

                service_start_fallback_id = Timeout.add (250, () => {
                    service_start_fallback_id = 0;
                    service.start ();
                    return Source.REMOVE;
                });
            } else {
                service.start ();
            }
        }

        protected override void activate () {
            if (daemon_mode) {
                return;
            }
            handle_show (initial_query);
        }

        protected override void shutdown () {
            if (service_start_fallback_id != 0) {
                Source.remove (service_start_fallback_id);
                service_start_fallback_id = 0;
            }
            if (fallback_bridge != null) {
                fallback_bridge.stop ();
                fallback_bridge = null;
            }
            if (bus_owner_id != 0) {
                Bus.unown_name (bus_owner_id);
                bus_owner_id = 0;
            }
            service.shutdown ();
            base.shutdown ();
        }

        private void register_dbus () {
            bus_owner_id = Bus.own_name (
                BusType.SESSION,
                DBUS_NAME,
                BusNameOwnerFlags.NONE,
                on_bus_acquired,
                () => {},
                () => {
                    warning ("Could not acquire D-Bus name %s (another daemon may be running)", DBUS_NAME);
                    quit ();
                }
            );
        }

        private void on_bus_acquired (DBusConnection conn) {
            try {
                dbus_service = new LauncherDBusService (this);
                dbus_reg_id = conn.register_object (DBUS_PATH, dbus_service);
            } catch (IOError e) {
                warning ("Failed to register D-Bus object %s: %s", DBUS_PATH, e.message);
                quit ();
            }
        }

        private void ensure_window () {
            if (win == null) {
                win = new LauncherWindow (this, config, service, keep_open, prefer_dark, fallback_bridge);
                if (!daemon_mode && keep_open) {
                    win.close_request.connect (() => {
                        quit ();
                        return false;
                    });
                }
            }
        }

        public void handle_toggle () {
            config.reload ();
            if (!config.enabled && (win == null || !win.visible)) {
                return;
            }
            service.set_max_results (config.max_results);
            ensure_window ();

            if (win.visible) {
                if (win.within_toggle_debounce ()) {
                    win.present ();
                    return;
                }
                win.hide_launcher ();
            } else {
                apply_color_scheme ();
                win.open_launcher (null);
            }
        }

        public void handle_show (string? query) {
            config.reload ();
            if (!config.enabled && daemon_mode) {
                return;
            }
            service.set_max_results (config.max_results);
            ensure_window ();
            apply_color_scheme ();
            win.open_launcher (query);
        }

        public void handle_hide () {
            if (win != null && win.visible) {
                win.hide_launcher ();
            }
        }

        public bool is_window_visible () {
            return win != null && win.visible;
        }

        public void handle_reload_config () {
            config.reload ();
            service.set_max_results (config.max_results);
            if (!config.enabled && win != null && win.visible) {
                win.hide_launcher ();
            }
        }

        private bool detect_prefer_dark () {
            if (theme_override != null) {
                string t = theme_override.down ();
                if (t == "dark") {
                    return true;
                }
                if (t == "light") {
                    return false;
                }
            }

            string? gtk_theme_env = Environment.get_variable ("GTK_THEME");
            if (gtk_theme_env != null && gtk_theme_env.length > 0) {
                return gtk_theme_env.has_suffix (":dark");
            }

            var src = SettingsSchemaSource.get_default ();
            if (src != null) {
                var elem_schema = src.lookup ("io.elementary.settings-daemon.prefers-color-scheme", true);
                if (elem_schema != null && elem_schema.has_key ("color-scheme")) {
                    var s = new GLib.Settings ("io.elementary.settings-daemon.prefers-color-scheme");
                    string v = s.get_string ("color-scheme");
                    if (v == "dark" || v == "prefer-dark") {
                        return true;
                    }
                    if (v == "light" || v == "no-preference" || v == "default") {
                        // Also check GNOME interface schema before returning false
                    }
                }

                var gnome_schema = src.lookup ("org.gnome.desktop.interface", true);
                if (gnome_schema != null && gnome_schema.has_key ("color-scheme")) {
                    var s = new GLib.Settings ("org.gnome.desktop.interface");
                    if (s.get_string ("color-scheme") == "prefer-dark") {
                        return true;
                    }
                }
            }
            return false;
        }

        private void apply_color_scheme () {
            prefer_dark = detect_prefer_dark ();
            var settings = Gtk.Settings.get_default ();
            if (settings != null) {
                var prop = settings.get_class ().find_property ("gtk-interface-color-scheme");
                if (prop != null) {
                    // GTK_INTERFACE_COLOR_SCHEME_DARK = 2, LIGHT = 3 (GTK 4.20+); keep GTK 4.14 build compat
                    settings.set ("gtk-interface-color-scheme", prefer_dark ? 2 : 3);
                } else {
                    settings.set ("gtk-application-prefer-dark-theme", prefer_dark);
                }
            }
            if (win != null) {
                win.set_dark_theme (prefer_dark);
            }
        }

        private void setup_theme_watchers () {
            if (theme_watchers.length > 0 || theme_override != null) {
                return;
            }
            var src = SettingsSchemaSource.get_default ();
            if (src == null) {
                return;
            }
            string[] schemas = {
                "io.elementary.settings-daemon.prefers-color-scheme",
                "org.gnome.desktop.interface"
            };
            foreach (unowned string schema_id in schemas) {
                var schema = src.lookup (schema_id, true);
                if (schema != null && schema.has_key ("color-scheme")) {
                    var gs = new GLib.Settings (schema_id);
                    gs.changed["color-scheme"].connect (() => {
                        apply_color_scheme ();
                    });
                    theme_watchers.add (gs);
                }
            }
        }

        private void load_theme_and_css () {
            if (css_loaded) {
                apply_color_scheme ();
                return;
            }
            css_loaded = true;

            apply_color_scheme ();
            setup_theme_watchers ();

            var display = Gdk.Display.get_default ();
            if (display != null) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string (LAUNCHER_CSS);
                Gtk.StyleContext.add_provider_for_display (
                    display,
                    provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
                );
            }
        }
    }

    private static bool try_toggle_running_daemon () {
        try {
            var conn = Bus.get_sync (BusType.SESSION, null);
            conn.call_sync (
                DBUS_NAME,
                DBUS_PATH,
                DBUS_NAME,
                "Toggle",
                null,
                null,
                DBusCallFlags.NO_AUTO_START,
                1500,
                null
            );
            return true;
        } catch (Error e) {
            return false;
        }
    }

    public static int main (string[] args) {
        bool daemon_mode = false;
        bool keep_open = false;
        string? initial_query = null;
        string? theme_override = null;

        for (int i = 1; i < args.length; i++) {
            string arg = args[i];
            if (arg == "--daemon") {
                daemon_mode = true;
            } else if (arg == "--keep-open") {
                keep_open = true;
            } else if (arg.has_prefix ("--query=")) {
                initial_query = arg.substring ("--query=".length);
            } else if (arg == "--query" && i + 1 < args.length) {
                initial_query = args[++i];
            } else if (arg.has_prefix ("--theme=")) {
                theme_override = arg.substring ("--theme=".length);
            } else if (arg == "--theme" && i + 1 < args.length) {
                theme_override = args[++i];
            } else if (arg == "--help" || arg == "-h") {
                print ("Usage: pantheon-launcher [--daemon] [--keep-open] [--query=<text>] [--theme=dark|light]\n");
                return 0;
            }
        }

        // Default invocation without special QA/daemon flags: toggle running daemon fast
        if (!daemon_mode && !keep_open && initial_query == null && theme_override == null) {
            if (try_toggle_running_daemon ()) {
                return 0;
            }
        }

        var app = new LauncherApp (daemon_mode, keep_open, initial_query, theme_override);
        string[] empty_args = { args[0] };
        return app.run (empty_args);
    }
}
