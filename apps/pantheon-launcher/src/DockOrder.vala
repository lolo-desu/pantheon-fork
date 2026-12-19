/*
 * Copyright (C) 2026 Milo / Pantheon Plus
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Tracks io.elementary.dock's pinned `launchers` order dynamically so the
 * launcher open-window list always follows the Dock's left-to-right order.
 */

namespace PantheonLauncher {

    public class DockOrderTracker : GLib.Object {
        public signal void changed ();

        private GLib.Settings? dock_settings = null;
        private ulong changed_handler_id = 0;
        private HashTable<string, int> dock_order;

        public DockOrderTracker () {
            dock_order = new HashTable<string, int> (str_hash, str_equal);
            init_watcher ();
        }

        private void init_watcher () {
            var schema_source = SettingsSchemaSource.get_default ();
            if (schema_source == null) {
                return;
            }
            var schema = schema_source.lookup ("io.elementary.dock", true);
            if (schema == null || !schema.has_key ("launchers")) {
                return;
            }
            dock_settings = new GLib.Settings ("io.elementary.dock");
            changed_handler_id = dock_settings.changed["launchers"].connect (() => {
                reload ();
                changed ();
            });
            reload ();
        }

        public void reload () {
            dock_order.remove_all ();
            if (dock_settings == null) {
                return;
            }
            string[] launchers = dock_settings.get_strv ("launchers");
            for (int i = 0; i < launchers.length; i++) {
                string key = normalize_desktop_id (launchers[i]);
                if (key.length > 0 && !dock_order.contains (key)) {
                    dock_order.insert (key, i);
                }
            }
        }

        public void cleanup () {
            if (dock_settings != null) {
                if (changed_handler_id != 0 && SignalHandler.is_connected (dock_settings, changed_handler_id)) {
                    dock_settings.disconnect (changed_handler_id);
                }
                changed_handler_id = 0;
                dock_settings = null;
            }
            dock_order.remove_all ();
        }

        public string resolve_app_key (
            string?[] candidates,
            string fallback_key,
            out int dock_index
        ) {
            dock_index = int.MAX;
            string first_norm = "";
            foreach (unowned string? cand in candidates) {
                string norm = normalize_desktop_id (cand);
                if (norm.length == 0) {
                    continue;
                }
                if (first_norm.length == 0) {
                    first_norm = norm;
                }
                if (dock_order.contains (norm)) {
                    dock_index = dock_order.lookup (norm);
                    return norm;
                }
            }
            return (first_norm.length > 0) ? first_norm : fallback_key;
        }

        public static string normalize_desktop_id (string? raw) {
            if (raw == null) {
                return "";
            }
            string s = raw.strip ();
            if (s.length == 0) {
                return "";
            }
            if (s.index_of_char ('/') >= 0) {
                s = Path.get_basename (s);
            }
            s = s.down ();
            if (s.has_suffix (".desktop")) {
                s = s.substring (0, s.length - 8);
            }
            return s;
        }
    }
}
