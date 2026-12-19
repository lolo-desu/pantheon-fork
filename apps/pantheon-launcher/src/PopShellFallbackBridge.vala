/*
 * Copyright (C) 2026 Milo / Pantheon Plus
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Lightweight fallback D-Bus bridge exposing com.System76.PopShell at
 * /com/System76/PopShell by delegating to Gala's built-in
 * org.pantheon.gala.DesktopIntegration interface.
 *
 * Claims com.System76.PopShell with ALLOW_REPLACEMENT (without REPLACE) so
 * Gala's native libpop-shell.so plugin takes over seamlessly whenever loaded.
 */

namespace PantheonLauncher {

    public struct FallbackWindowEntity {
        public uint32 gen;
        public uint32 id;
    }

    public struct FallbackWindowItem {
        public FallbackWindowEntity entity;
        public string name;
        public string description;
        public string desktop_entry;
    }

    [DBus (name = "com.System76.PopShell")]
    public class PopShellFallbackService : GLib.Object {
        private const string GALA_BUS = "org.pantheon.gala";
        private const string GALA_PATH = "/org/pantheon/gala/DesktopInterface";
        private const string GALA_IFACE = "org.pantheon.gala.DesktopIntegration";

        private class WindowCandidate : GLib.Object {
            public uint64 uid;
            public string title;
            public string description;
            public string desktop_entry;
            public int dock_index;
            public string app_key;
            public uint64 app_first_uid;
        }

        private unowned DBusConnection conn;
        private DockOrderTracker dock_order;
        private HashTable<uint64?, string> last_desktop_entries;

        public PopShellFallbackService (DBusConnection conn) {
            this.conn = conn;
            this.dock_order = new DockOrderTracker ();
            this.last_desktop_entries = new HashTable<uint64?, string> (uint64_hash, uint64_equal);
        }

        [DBus (visible = false)]
        public void cleanup () {
            dock_order.cleanup ();
            last_desktop_entries.remove_all ();
        }

        [DBus (visible = false)]
        public string? lookup_cached_desktop_entry (uint64 entity_key) {
            return last_desktop_entries.lookup (entity_key);
        }

        public FallbackWindowItem[] window_list () throws DBusError, IOError {
            Variant? win_reply = null;
            try {
                win_reply = conn.call_sync (
                    GALA_BUS,
                    GALA_PATH,
                    GALA_IFACE,
                    "GetWindows",
                    null,
                    new VariantType ("(a(ta{sv}))"),
                    DBusCallFlags.NO_AUTO_START,
                    1000,
                    null
                );
            } catch (Error e) {
                debug ("PopShellFallback: GetWindows failed: %s", e.message);
                return new FallbackWindowItem[0];
            }

            if (win_reply == null || win_reply.n_children () < 1) {
                return new FallbackWindowItem[0];
            }

            int active_ws = query_gala_int ("GetActiveWorkspace", 0);
            int n_ws = query_gala_int ("GetNWorkspaces", 1);

            var list_var = win_reply.get_child_value (0);
            size_t count = list_var.n_children ();
            var candidates = new GenericArray<WindowCandidate> ();
            var min_uid_by_app = new HashTable<string, uint64?> (str_hash, str_equal);
            last_desktop_entries.remove_all ();

            for (size_t i = 0; i < count; i++) {
                var entry = list_var.get_child_value (i);
                if (entry.n_children () < 2) {
                    continue;
                }

                uint64 uid = entry.get_child_value (0).get_uint64 ();
                var dict = new VariantDict (entry.get_child_value (1));

                string raw_title = "";
                string app_id = "";
                string wm_class = "";
                int32 ws_idx = -1;
                bool on_all_ws = false;

                dict.lookup ("title", "s", out raw_title);
                dict.lookup ("app-id", "s", out app_id);
                dict.lookup ("wm-class", "s", out wm_class);
                dict.lookup ("workspace-index", "i", out ws_idx);
                dict.lookup ("on-all-workspaces", "b", out on_all_ws);

                if (is_excluded_id (app_id) || is_excluded_id (wm_class)) {
                    continue;
                }

                string app_name;
                string desktop_entry;
                resolve_app_metadata (app_id, wm_class, out app_name, out desktop_entry);

                string title = raw_title.strip ();
                if (title.length == 0) {
                    title = (app_name.length > 0) ? app_name : I18n.tr ("Window", "窗口");
                }

                string description = app_name;
                if (n_ws > 1 && !on_all_ws && ws_idx >= 0 && ws_idx != active_ws) {
                    string ws_label = I18n.tr ("Workspace %d", "工作区 %d").printf (ws_idx + 1);
                    description = (app_name.length > 0)
                        ? "%s · %s".printf (app_name, ws_label)
                        : ws_label;
                }

                string?[] match_candidates = { desktop_entry, app_id, wm_class, app_name };
                int dock_idx;
                string app_key = dock_order.resolve_app_key (
                    match_candidates,
                    "win:%llu".printf (uid),
                    out dock_idx
                );

                var cand = new WindowCandidate ();
                cand.uid = uid;
                cand.title = title;
                cand.description = description;
                cand.desktop_entry = desktop_entry;
                cand.dock_index = dock_idx;
                cand.app_key = app_key;
                cand.app_first_uid = uid;
                candidates.add (cand);

                uint64? cur_min = min_uid_by_app.lookup (app_key);
                if (cur_min == null || uid < (!) cur_min) {
                    min_uid_by_app.insert (app_key, uid);
                }

                if (desktop_entry.length > 0) {
                    last_desktop_entries.insert (uid, desktop_entry);
                } else if (app_key.length > 0) {
                    last_desktop_entries.insert (uid, app_key);
                }
            }

            for (uint i = 0; i < candidates.length; i++) {
                var c = candidates[i];
                uint64? min_uid = min_uid_by_app.lookup (c.app_key);
                if (min_uid != null) {
                    c.app_first_uid = (!) min_uid;
                }
            }

            // Fixed left-to-right Dock order (never MRU):
            // 1. Pinned Dock apps strictly by io.elementary.dock launchers index 0..N-1.
            // 2. Unpinned running apps after all pinned apps, grouped by app and sorted
            //    by their earliest open window's stable creation uid.
            // 3. Multiple windows of the same app in stable ascending creation uid order.
            candidates.sort ((a, b) => {
                if (a.dock_index != b.dock_index) {
                    return (a.dock_index < b.dock_index) ? -1 : 1;
                }
                if (a.dock_index == int.MAX) {
                    if (a.app_first_uid != b.app_first_uid) {
                        return (a.app_first_uid < b.app_first_uid) ? -1 : 1;
                    }
                    int key_cmp = strcmp (a.app_key, b.app_key);
                    if (key_cmp != 0) {
                        return key_cmp;
                    }
                }
                if (a.uid != b.uid) {
                    return (a.uid < b.uid) ? -1 : 1;
                }
                return 0;
            });

            FallbackWindowItem[] result = new FallbackWindowItem[candidates.length];
            for (uint i = 0; i < candidates.length; i++) {
                var c = candidates[i];
                result[i] = FallbackWindowItem () {
                    entity = FallbackWindowEntity () {
                        gen = (uint32) (c.uid >> 32),
                        id = (uint32) (c.uid & 0xffffffffU)
                    },
                    name = c.title,
                    description = c.description,
                    desktop_entry = c.desktop_entry
                };
            }
            return result;
        }

        public void window_focus (FallbackWindowEntity entity) throws DBusError, IOError {
            uint64 uid = ((uint64) entity.gen << 32) | (uint64) entity.id;
            conn.call.begin (
                GALA_BUS,
                GALA_PATH,
                GALA_IFACE,
                "FocusWindow",
                new Variant ("(t)", uid),
                null,
                DBusCallFlags.NO_AUTO_START,
                1000,
                null,
                (obj, res) => {
                    try {
                        conn.call.end (res);
                    } catch (Error e) {
                        debug ("PopShellFallback: FocusWindow(%llu) failed: %s", uid, e.message);
                    }
                }
            );
        }

        public void window_quit (FallbackWindowEntity entity) throws DBusError, IOError {
            // Gala's DesktopIntegration does not expose window close; native libpop-shell.so
            // takes over com.System76.PopShell automatically once Gala reloads.
            debug ("PopShellFallback: WindowQuit(%u, %u) no-op in fallback mode", entity.gen, entity.id);
        }

        public void window_highlight (FallbackWindowEntity entity) throws DBusError, IOError {
            // Live Alt+Tab-style window preview is provided by native libpop-shell.so in Gala;
            // no-op cleanly in fallback mode so launcher calls never raise D-Bus errors.
            debug ("PopShellFallback: WindowHighlight(%u, %u) no-op in fallback mode", entity.gen, entity.id);
        }

        public void clear_highlight () throws DBusError, IOError {
            debug ("PopShellFallback: ClearHighlight() no-op in fallback mode");
        }

        private int query_gala_int (string method, int fallback) {
            try {
                var reply = conn.call_sync (
                    GALA_BUS,
                    GALA_PATH,
                    GALA_IFACE,
                    method,
                    null,
                    new VariantType ("(i)"),
                    DBusCallFlags.NO_AUTO_START,
                    500,
                    null
                );
                if (reply != null && reply.n_children () >= 1) {
                    return reply.get_child_value (0).get_int32 ();
                }
            } catch (Error e) {
                // Ignore
            }
            return fallback;
        }

        private static bool is_excluded_id (string? raw) {
            if (raw == null || raw.length == 0) {
                return false;
            }
            string id = raw.strip ().down ();
            if (id.has_suffix (".desktop")) {
                id = id.substring (0, id.length - 8);
            }
            switch (id) {
                case "io.elementary.pantheon.launcher":
                case "pantheon-launcher":
                case "io.elementary.wingpanel":
                case "wingpanel":
                case "io.elementary.dock":
                case "plank":
                case "io.elementary.notifications":
                case "pantheon-snip":
                case "io.pantheon.snip":
                case "io.pantheon.snip.pin":
                case "gala-snip":
                    return true;
                default:
                    return false;
            }
        }

        private static void resolve_app_metadata (
            string app_id,
            string wm_class,
            out string app_name,
            out string desktop_entry
        ) {
            app_name = "";
            desktop_entry = "";

            string[] candidates = { app_id, wm_class };
            foreach (unowned string raw in candidates) {
                string clean = raw.strip ();
                if (clean.length == 0) {
                    continue;
                }
                var info = try_load_desktop_info (clean);
                if (info != null) {
                    unowned string? id = info.get_id ();
                    if (id != null && id.length > 0) {
                        desktop_entry = id;
                    }
                    unowned string? name = info.get_display_name ();
                    if (name != null && name.length > 0) {
                        app_name = name;
                    }
                    break;
                }
            }

            if (desktop_entry.length == 0 && app_id.strip ().has_suffix (".desktop")) {
                desktop_entry = app_id.strip ();
            }

            if (app_name.length == 0) {
                string clean_wm = wm_class.strip ();
                string clean_app = app_id.strip ();
                if (clean_wm.length > 0) {
                    app_name = clean_wm;
                } else if (clean_app.length > 0) {
                    app_name = clean_app.has_suffix (".desktop")
                        ? clean_app.substring (0, clean_app.length - 8)
                        : clean_app;
                }
            }
        }

        private static DesktopAppInfo? try_load_desktop_info (string raw) {
            string exact = raw.has_suffix (".desktop") ? raw : raw + ".desktop";
            var info = new DesktopAppInfo (exact);
            if (info != null) {
                return info;
            }
            string lower = exact.down ();
            if (lower != exact) {
                info = new DesktopAppInfo (lower);
                if (info != null) {
                    return info;
                }
            }
            return null;
        }

        private static uint uint64_hash (uint64? key) {
            if (key == null) {
                return 0;
            }
            uint64 v = (!) key;
            return (uint) (v ^ (v >> 32));
        }

        private static bool uint64_equal (uint64? a, uint64? b) {
            if (a == null || b == null) {
                return a == b;
            }
            uint64 va = (!) a;
            uint64 vb = (!) b;
            return va == vb;
        }
    }

    public class PopShellFallbackBridge : GLib.Object {
        private const string BUS_NAME = "com.System76.PopShell";
        private const string OBJECT_PATH = "/com/System76/PopShell";

        public signal void settled (bool acquired);
        public bool active { get; private set; default = false; }

        private uint bus_owner_id = 0;
        private uint object_reg_id = 0;
        private DBusConnection? bus_conn = null;
        private PopShellFallbackService? service = null;
        private bool did_settle = false;

        public string? lookup_cached_desktop_entry (uint64 entity_key) {
            if (service == null) {
                return null;
            }
            return service.lookup_cached_desktop_entry (entity_key);
        }

        public void start () {
            if (bus_owner_id != 0) {
                return;
            }
            did_settle = false;
            active = false;
            bus_owner_id = Bus.own_name (
                BusType.SESSION,
                BUS_NAME,
                BusNameOwnerFlags.ALLOW_REPLACEMENT,
                on_bus_acquired,
                on_name_acquired,
                on_name_lost
            );
        }

        public void stop () {
            active = false;
            unregister_object ();
            if (bus_owner_id != 0) {
                Bus.unown_name (bus_owner_id);
                bus_owner_id = 0;
            }
            bus_conn = null;
        }

        private void on_bus_acquired (DBusConnection conn) {
            bus_conn = conn;
            if (object_reg_id == 0) {
                try {
                    service = new PopShellFallbackService (conn);
                    object_reg_id = conn.register_object (OBJECT_PATH, service);
                } catch (IOError e) {
                    warning ("PopShellFallback: failed to register %s: %s", OBJECT_PATH, e.message);
                }
            }
        }

        private void on_name_acquired (DBusConnection conn, string name) {
            active = true;
            debug ("PopShellFallback: acquired %s (Gala DesktopIntegration fallback active)", name);
            emit_settled (true);
        }

        private void on_name_lost (DBusConnection? conn, string name) {
            active = false;
            debug ("PopShellFallback: %s owned by another service (yielding cleanly)", name);
            unregister_object ();
            emit_settled (false);
        }

        private void unregister_object () {
            if (bus_conn != null && object_reg_id != 0) {
                bus_conn.unregister_object (object_reg_id);
                object_reg_id = 0;
            }
            if (service != null) {
                service.cleanup ();
                service = null;
            }
        }

        private void emit_settled (bool acquired) {
            if (!did_settle) {
                did_settle = true;
                settled (acquired);
            }
        }
    }
}
