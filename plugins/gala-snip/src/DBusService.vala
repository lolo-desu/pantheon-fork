/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Session D-Bus service: org.pantheon.gala.Snip at /org/pantheon/gala/Snip
 * Exposes Start(), Cancel(), and IsActive() for zero-latency compositor-native capture.
 */

namespace GalaSnip {

    [DBus (name = "org.pantheon.gala.Snip")]
    public class SnipDBusObject : GLib.Object {
        public delegate bool StartCallback ();
        public delegate void CancelCallback ();
        public delegate bool IsActiveCallback ();

        private unowned StartCallback start_cb;
        private unowned CancelCallback cancel_cb;
        private unowned IsActiveCallback is_active_cb;

        public SnipDBusObject (StartCallback start_cb, CancelCallback cancel_cb, IsActiveCallback is_active_cb) {
            this.start_cb = start_cb;
            this.cancel_cb = cancel_cb;
            this.is_active_cb = is_active_cb;
        }

        public bool start () throws DBusError, IOError {
            return start_cb ();
        }

        public void cancel () throws DBusError, IOError {
            cancel_cb ();
        }

        public bool is_active () throws DBusError, IOError {
            return is_active_cb ();
        }
    }

    public class DBusService : GLib.Object {
        public const string BUS_NAME = "org.pantheon.gala.Snip";
        public const string OBJECT_PATH = "/org/pantheon/gala/Snip";

        private DBusConnection? conn = null;
        private SnipDBusObject dbus_obj;
        private uint reg_id = 0;
        private uint own_id = 0;

        public DBusService (
            SnipDBusObject.StartCallback start_cb,
            SnipDBusObject.CancelCallback cancel_cb,
            SnipDBusObject.IsActiveCallback is_active_cb
        ) {
            dbus_obj = new SnipDBusObject (start_cb, cancel_cb, is_active_cb);
        }

        public void start () {
            if (own_id != 0) {
                return;
            }
            own_id = Bus.own_name (
                BusType.SESSION,
                BUS_NAME,
                BusNameOwnerFlags.ALLOW_REPLACEMENT | BusNameOwnerFlags.REPLACE,
                on_bus_acquired,
                on_name_acquired,
                on_name_lost
            );
        }

        public void stop () {
            if (reg_id != 0 && conn != null) {
                conn.unregister_object (reg_id);
                reg_id = 0;
            }
            if (own_id != 0) {
                Bus.unown_name (own_id);
                own_id = 0;
            }
            conn = null;
        }

        private void on_bus_acquired (DBusConnection connection, string name) {
            conn = connection;
            try {
                reg_id = conn.register_object (OBJECT_PATH, dbus_obj);
            } catch (IOError e) {
                warning ("gala-snip: failed to register D-Bus object on %s: %s", OBJECT_PATH, e.message);
            }
        }

        private void on_name_acquired (DBusConnection connection, string name) {
            message ("gala-snip: D-Bus service ready on %s (%s)", BUS_NAME, OBJECT_PATH);
        }

        private void on_name_lost (DBusConnection? connection, string name) {
            warning ("gala-snip: lost D-Bus name %s", name);
        }
    }
}
