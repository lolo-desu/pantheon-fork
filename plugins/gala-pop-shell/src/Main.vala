/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Gala 8.6.2 (Mutter 51) native Pop Shell D-Bus window switcher plugin.
 * Exposes com.System76.PopShell at /com/System76/PopShell for pop-launcher.
 */

namespace GalaPopShell {

    public class Plugin : Gala.Plugin {
        private DBusConnection? conn = null;
        private PopShellDBus? dbus_obj = null;
        private uint reg_id = 0;
        private uint own_id = 0;

        public override void initialize (Gala.WindowManager wm) {
            unowned string? session_type = Environment.get_variable ("GALA_SESSION_TYPE");
            unowned string? session_class = Environment.get_variable ("XDG_SESSION_CLASS");
            if (Gala.SessionSettings.is_greeter () ||
                session_type == "greeter" ||
                session_type == "installer" ||
                session_class == "greeter") {
                message ("gala-pop-shell: skipping initialization in non-user session (type=%s, class=%s)",
                    session_type ?? "none", session_class ?? "none");
                return;
            }

            dbus_obj = new PopShellDBus (wm);
            own_id = Bus.own_name (
                BusType.SESSION,
                PopShellDBus.BUS_NAME,
                BusNameOwnerFlags.ALLOW_REPLACEMENT | BusNameOwnerFlags.REPLACE,
                on_bus_acquired,
                on_name_acquired,
                on_name_lost
            );

            message ("gala-pop-shell: initialized Pop Shell window switcher plugin");
        }

        public override void destroy () {
            if (reg_id != 0 && conn != null) {
                conn.unregister_object (reg_id);
                reg_id = 0;
            }

            if (own_id != 0) {
                Bus.unown_name (own_id);
                own_id = 0;
            }

            if (dbus_obj != null) {
                dbus_obj.cleanup ();
                dbus_obj = null;
            }

            conn = null;
        }

        private void on_bus_acquired (DBusConnection connection, string name) {
            conn = connection;
            if (dbus_obj == null) {
                return;
            }

            try {
                reg_id = conn.register_object (PopShellDBus.OBJECT_PATH, dbus_obj);
            } catch (IOError e) {
                warning ("gala-pop-shell: failed to register D-Bus object on %s: %s",
                    PopShellDBus.OBJECT_PATH, e.message);
            }
        }

        private void on_name_acquired (DBusConnection connection, string name) {
            message ("gala-pop-shell: D-Bus service ready on %s (%s)",
                PopShellDBus.BUS_NAME, PopShellDBus.OBJECT_PATH);
        }

        private void on_name_lost (DBusConnection? connection, string name) {
            warning ("gala-pop-shell: lost D-Bus name %s", name);
        }
    }
}

public Gala.PluginInfo register_plugin () {
    return Gala.PluginInfo () {
        name = "Pop Shell Window Switcher",
        author = "Milo / Pantheon Tools",
        plugin_type = typeof (GalaPopShell.Plugin),
        provides = Gala.PluginFunction.ADDITION,
        load_priority = Gala.LoadPriority.DEFERRED
    };
}
