/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Complete org.kde.impanel / org.kde.impanel2 D-Bus service for Fcitx5's
 * built-in kimpanel addon (verified against /usr/lib/fcitx5/libkimpanel.so).
 */

namespace GalaKimpanel {

    [DBus (name = "org.kde.impanel")]
    public class ImpanelV1Object : GLib.Object {
        public signal void panel_created ();
        public signal void select_candidate (int index);
        public signal void lookup_table_page_up ();
        public signal void lookup_table_page_down ();
        public signal void trigger_property (string key);
        public signal void configure ();
        public signal void reload_config ();
        public signal void exit ();
    }

    [DBus (name = "org.kde.impanel2")]
    public class ImpanelV2Object : GLib.Object {
        [DBus (visible = false)]
        public signal void spot_rect_changed (int x, int y, int w, int h, bool relative, double scale);

        [DBus (visible = false)]
        public signal void lookup_table_changed (
            string[] labels,
            string[] texts,
            string[] attrs,
            bool has_prev,
            bool has_next,
            int cursor,
            int layout
        );

        public signal void panel_created2 ();

        public void set_spot_rect (int x, int y, int w, int h) throws DBusError, IOError {
            spot_rect_changed (x, y, w, h, false, 1.0);
        }

        public void set_relative_spot_rect (int x, int y, int w, int h) throws DBusError, IOError {
            spot_rect_changed (x, y, w, h, true, 1.0);
        }

        public void set_relative_spot_rect_v2 (int x, int y, int w, int h, double scale) throws DBusError, IOError {
            spot_rect_changed (x, y, w, h, true, scale > 0.0 ? scale : 1.0);
        }

        public void set_lookup_table (
            string[] label,
            string[] text,
            string[] attr,
            bool has_prev,
            bool has_next,
            int cursor,
            int layout
        ) throws DBusError, IOError {
            lookup_table_changed (label, text, attr, has_prev, has_next, cursor, layout);
        }
    }

    public class DBusService : GLib.Object {
        public const string BUS_NAME = "org.kde.impanel";
        public const string OBJECT_PATH = "/org/kde/impanel";
        public const string FCITX_KIMPANEL_NAME = "org.kde.kimpanel.inputmethod";
        public const string FCITX_KIMPANEL_IFACE = "org.kde.kimpanel.inputmethod";

        private DBusConnection? conn = null;
        private ImpanelV1Object v1_obj;
        private ImpanelV2Object v2_obj;
        private uint v1_reg_id = 0;
        private uint v2_reg_id = 0;
        private uint own_id = 0;
        private uint watch_id = 0;
        private uint signal_sub_id = 0;
        private bool backend_active = false;

        public signal void spot_rect_updated (int x, int y, int w, int h, bool relative, double scale);
        public signal void lookup_table_updated (
            string[] labels,
            string[] texts,
            bool has_prev,
            bool has_next,
            int cursor,
            int layout
        );
        public signal void lookup_table_cursor_updated (int cursor);
        public signal void preedit_text_updated (string text);
        public signal void preedit_caret_updated (int caret);
        public signal void aux_text_updated (string text);
        public signal void show_preedit_changed (bool show);
        public signal void show_aux_changed (bool show);
        public signal void show_lookup_table_changed (bool show);
        public signal void enable_changed (bool enabled);
        public signal void properties_registered (string[] props);
        public signal void property_updated (string prop);
        public signal void property_removed (string key);
        public signal void menu_exec_requested (string[] items);
        public signal void backend_state_changed (bool active);
        public signal void bus_acquired (DBusConnection connection);

        public DBusService () {
            v1_obj = new ImpanelV1Object ();
            v2_obj = new ImpanelV2Object ();

            v2_obj.spot_rect_changed.connect ((x, y, w, h, rel, sc) => {
                spot_rect_updated (x, y, w, h, rel, sc);
            });

            v2_obj.lookup_table_changed.connect ((labels, texts, attrs, has_prev, has_next, cursor, layout) => {
                lookup_table_updated (labels, texts, has_prev, has_next, cursor, layout);
            });
        }

        public void start () {
            own_id = Bus.own_name (
                BusType.SESSION,
                BUS_NAME,
                BusNameOwnerFlags.ALLOW_REPLACEMENT | BusNameOwnerFlags.REPLACE,
                on_bus_acquired,
                on_name_acquired,
                on_name_lost
            );

            watch_id = Bus.watch_name (
                BusType.SESSION,
                FCITX_KIMPANEL_NAME,
                BusNameWatcherFlags.NONE,
                on_fcitx_appeared,
                on_fcitx_vanished
            );
        }

        public void stop () {
            if (signal_sub_id != 0 && conn != null) {
                conn.signal_unsubscribe (signal_sub_id);
                signal_sub_id = 0;
            }
            if (v1_reg_id != 0 && conn != null) {
                conn.unregister_object (v1_reg_id);
                v1_reg_id = 0;
            }
            if (v2_reg_id != 0 && conn != null) {
                conn.unregister_object (v2_reg_id);
                v2_reg_id = 0;
            }
            if (watch_id != 0) {
                Bus.unwatch_name (watch_id);
                watch_id = 0;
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
                v1_reg_id = conn.register_object (OBJECT_PATH, v1_obj);
                v2_reg_id = conn.register_object (OBJECT_PATH, v2_obj);
            } catch (IOError e) {
                warning ("gala-kimpanel: failed to register D-Bus objects on %s: %s", OBJECT_PATH, e.message);
                return;
            }

            signal_sub_id = conn.signal_subscribe (
                null,
                FCITX_KIMPANEL_IFACE,
                null,
                null,
                null,
                DBusSignalFlags.NONE,
                on_kimpanel_signal
            );

            bus_acquired (conn);
        }

        private void on_name_acquired (DBusConnection connection, string name) {
            emit_panel_created ();
        }

        private void on_name_lost (DBusConnection? connection, string name) {
            warning ("gala-kimpanel: lost D-Bus name %s", name);
            if (backend_active) {
                backend_active = false;
                backend_state_changed (false);
            }
        }

        private void on_fcitx_appeared (DBusConnection connection, string name, string name_owner) {
            backend_active = true;
            backend_state_changed (true);
            emit_panel_created ();
        }

        private void on_fcitx_vanished (DBusConnection connection, string name) {
            backend_active = false;
            backend_state_changed (false);
        }

        public void emit_panel_created () {
            if (conn == null) {
                return;
            }
            v1_obj.panel_created ();
            v2_obj.panel_created2 ();
        }

        public void emit_select_candidate (int index) {
            if (conn == null) {
                return;
            }
            v1_obj.select_candidate (index);
        }

        public void emit_page_up () {
            if (conn == null) {
                return;
            }
            v1_obj.lookup_table_page_up ();
        }

        public void emit_page_down () {
            if (conn == null) {
                return;
            }
            v1_obj.lookup_table_page_down ();
        }

        public void emit_trigger_property (string key) {
            if (conn == null) {
                return;
            }
            v1_obj.trigger_property (key);
        }

        public void emit_configure () {
            if (conn == null) {
                return;
            }
            v1_obj.configure ();
        }

        public void emit_reload_config () {
            if (conn == null) {
                return;
            }
            v1_obj.reload_config ();
        }

        public void emit_exit () {
            if (conn == null) {
                return;
            }
            v1_obj.exit ();
        }

        public unowned DBusConnection? get_connection () {
            return conn;
        }

        private void on_kimpanel_signal (
            DBusConnection connection,
            string? sender_name,
            string object_path,
            string interface_name,
            string signal_name,
            Variant parameters
        ) {
            switch (signal_name) {
                case "ShowPreedit":
                    if (parameters.is_of_type (new VariantType ("(b)"))) {
                        show_preedit_changed (parameters.get_child_value (0).get_boolean ());
                    }
                    break;

                case "ShowAux":
                    if (parameters.is_of_type (new VariantType ("(b)"))) {
                        show_aux_changed (parameters.get_child_value (0).get_boolean ());
                    }
                    break;

                case "ShowLookupTable":
                    if (parameters.is_of_type (new VariantType ("(b)"))) {
                        show_lookup_table_changed (parameters.get_child_value (0).get_boolean ());
                    }
                    break;

                case "UpdatePreeditText":
                    if (parameters.is_of_type (new VariantType ("(ss)"))) {
                        preedit_text_updated (parameters.get_child_value (0).get_string ());
                    }
                    break;

                case "UpdatePreeditCaret":
                    if (parameters.is_of_type (new VariantType ("(i)"))) {
                        preedit_caret_updated (parameters.get_child_value (0).get_int32 ());
                    }
                    break;

                case "UpdateAux":
                    if (parameters.is_of_type (new VariantType ("(ss)"))) {
                        aux_text_updated (parameters.get_child_value (0).get_string ());
                    }
                    break;

                case "UpdateLookupTableCursor":
                    if (parameters.is_of_type (new VariantType ("(i)"))) {
                        lookup_table_cursor_updated (parameters.get_child_value (0).get_int32 ());
                    }
                    break;

                case "UpdateLookupTable":
                    // Legacy kimpanel v1 fallback: (asasasbb)
                    if (parameters.is_of_type (new VariantType ("(asasasbb)"))) {
                        string[] labels = parameters.get_child_value (0).dup_strv ();
                        string[] texts = parameters.get_child_value (1).dup_strv ();
                        bool has_prev = parameters.get_child_value (3).get_boolean ();
                        bool has_next = parameters.get_child_value (4).get_boolean ();
                        lookup_table_updated (labels, texts, has_prev, has_next, 0, 0);
                    }
                    break;

                case "UpdateSpotLocation":
                    if (parameters.is_of_type (new VariantType ("(ii)"))) {
                        int x = parameters.get_child_value (0).get_int32 ();
                        int y = parameters.get_child_value (1).get_int32 ();
                        spot_rect_updated (x, y, 0, 0, false, 1.0);
                    }
                    break;

                case "Enable":
                    if (parameters.is_of_type (new VariantType ("(b)"))) {
                        enable_changed (parameters.get_child_value (0).get_boolean ());
                    }
                    break;

                case "RegisterProperties":
                    if (parameters.is_of_type (new VariantType ("(as)"))) {
                        properties_registered (parameters.get_child_value (0).dup_strv ());
                    }
                    break;

                case "UpdateProperty":
                    if (parameters.is_of_type (new VariantType ("(s)"))) {
                        property_updated (parameters.get_child_value (0).get_string ());
                    }
                    break;

                case "RemoveProperty":
                    if (parameters.is_of_type (new VariantType ("(s)"))) {
                        property_removed (parameters.get_child_value (0).get_string ());
                    }
                    break;

                case "ExecMenu":
                    if (parameters.is_of_type (new VariantType ("(as)"))) {
                        menu_exec_requested (parameters.get_child_value (0).dup_strv ());
                    }
                    break;

                default:
                    break;
            }
        }
    }
}
