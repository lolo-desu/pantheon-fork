/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Gala 8.6.2 pure-Wayland kimpanel (org.kde.impanel) compositor plugin.
 */

namespace GalaKimpanel {

    public class Plugin : Gala.Plugin {
        private unowned Gala.WindowManager? wm = null;
        private UserConfig user_config;
        private PanelState state;
        private PopupActor? popup = null;
        private DBusService? dbus_service = null;
        private TrayBridge? tray_bridge = null;

        private GLib.Settings? elem_color_settings = null;
        private GLib.Settings? gnome_iface_settings = null;
        private FileMonitor? settings_monitor = null;
        private string pp_conf_path = "";
        private uint64 pp_conf_mtime_sec = 0;
        private uint32 pp_conf_mtime_usec = 0;
        private bool has_gnome_color_scheme = false;
        private bool has_gnome_text_scaling = false;
        private bool has_gnome_gtk_theme = false;
        private bool has_gnome_accent_color = false;
        private ulong style_notify_id = 0;
        private ulong accent_notify_id = 0;
        private bool actor_tracked = false;

        public override void initialize (Gala.WindowManager wm) {
            unowned string? session_type = Environment.get_variable ("GALA_SESSION_TYPE");
            if (session_type == "greeter" || session_type == "installer") {
                message ("gala-kimpanel: skipping initialization in %s session", session_type);
                return;
            }

            this.wm = wm;

            user_config = new UserConfig ();
            user_config.load_from_fcitx5 ();
            user_config.load_from_pantheon_plus ();

            state = new PanelState ();
            apply_user_config_to_state ();

            pp_conf_path = PantheonPlus.SettingsConf.config_path (
                Path.build_filename ("pantheon-plus", "settings.conf")
            );
            record_settings_mtime ();
            settings_monitor = PantheonPlus.SettingsConf.watch_file (pp_conf_path, () => {
                reload_pantheon_plus_settings (true);
            }, 80);

            init_color_scheme_watchers ();

            popup = new PopupActor (wm, state);
            popup.wheel_for_paging = user_config.wheel_for_paging;
            popup.visibility_toggled.connect (on_popup_visibility_toggled);
            wm.ui_group.add_child (popup);

            dbus_service = new DBusService ();
            tray_bridge = new TrayBridge (dbus_service);

            popup.candidate_clicked.connect ((idx) => {
                dbus_service.emit_select_candidate (idx);
            });
            popup.page_up_requested.connect (() => {
                dbus_service.emit_page_up ();
            });
            popup.page_down_requested.connect (() => {
                dbus_service.emit_page_down ();
            });

            dbus_service.spot_rect_updated.connect ((x, y, w, h, rel, sc) => {
                popup.set_spot_rect (x, y, w, h, rel, sc);
            });

            dbus_service.lookup_table_updated.connect ((labels, texts, has_prev, has_next, cursor, layout) => {
                ensure_settings_fresh ();
                state.labels = labels;
                state.texts = texts;
                state.has_prev = has_prev;
                state.has_next = has_next;
                state.cursor_index = cursor;
                state.layout_hint = layout;
                state.hovered_candidate = -1;
                state.hovered_prev = false;
                state.hovered_next = false;
                popup.sync_from_state ();
            });

            dbus_service.lookup_table_cursor_updated.connect ((cursor) => {
                if (state.cursor_index != cursor) {
                    state.cursor_index = cursor;
                    popup.redraw_only ();
                }
            });

            dbus_service.preedit_text_updated.connect ((text) => {
                if (state.preedit_text != text) {
                    state.preedit_text = text;
                    popup.sync_from_state ();
                }
            });

            dbus_service.preedit_caret_updated.connect ((caret) => {
                if (state.preedit_caret != caret) {
                    state.preedit_caret = caret;
                    popup.redraw_only ();
                }
            });

            dbus_service.aux_text_updated.connect ((text) => {
                if (state.aux_text != text) {
                    state.aux_text = text;
                    popup.sync_from_state ();
                }
            });

            dbus_service.show_preedit_changed.connect ((show) => {
                if (state.show_preedit != show) {
                    state.show_preedit = show;
                    popup.sync_from_state ();
                }
            });

            dbus_service.show_aux_changed.connect ((show) => {
                if (state.show_aux != show) {
                    state.show_aux = show;
                    popup.sync_from_state ();
                }
            });

            dbus_service.show_lookup_table_changed.connect ((show) => {
                if (show) {
                    ensure_settings_fresh ();
                }
                if (state.show_lookup != show) {
                    state.show_lookup = show;
                    popup.sync_from_state ();
                }
            });

            dbus_service.enable_changed.connect ((enabled) => {
                if (!enabled) {
                    state.show_preedit = false;
                    state.show_aux = false;
                    state.show_lookup = false;
                    popup.hide_popup ();
                }
            });

            dbus_service.properties_registered.connect ((props) => {
                tray_bridge.on_properties_registered (props);
            });
            dbus_service.property_updated.connect ((prop) => {
                tray_bridge.on_property_updated (prop);
            });
            dbus_service.property_removed.connect ((key) => {
                tray_bridge.on_property_removed (key);
            });

            dbus_service.backend_state_changed.connect ((active) => {
                tray_bridge.set_active (active);
                if (!active) {
                    state.show_preedit = false;
                    state.show_aux = false;
                    state.show_lookup = false;
                    popup.hide_popup ();
                } else {
                    user_config.load_from_fcitx5 ();
                    user_config.load_from_pantheon_plus ();
                    apply_user_config_to_state ();
                    popup.wheel_for_paging = user_config.wheel_for_paging;
                }
            });

            dbus_service.start ();
        }

        private void record_settings_mtime () {
            if (pp_conf_path.length == 0) {
                return;
            }
            try {
                var info = File.new_for_path (pp_conf_path).query_info (
                    FileAttribute.TIME_MODIFIED + "," + FileAttribute.TIME_MODIFIED_USEC,
                    FileQueryInfoFlags.NONE
                );
                pp_conf_mtime_sec = info.get_attribute_uint64 (FileAttribute.TIME_MODIFIED);
                pp_conf_mtime_usec = info.get_attribute_uint32 (FileAttribute.TIME_MODIFIED_USEC);
            } catch (Error e) {
                pp_conf_mtime_sec = 0;
                pp_conf_mtime_usec = 0;
            }
        }

        private void ensure_settings_fresh () {
            if (pp_conf_path.length == 0) {
                return;
            }
            try {
                var info = File.new_for_path (pp_conf_path).query_info (
                    FileAttribute.TIME_MODIFIED + "," + FileAttribute.TIME_MODIFIED_USEC,
                    FileQueryInfoFlags.NONE
                );
                uint64 sec = info.get_attribute_uint64 (FileAttribute.TIME_MODIFIED);
                uint32 usec = info.get_attribute_uint32 (FileAttribute.TIME_MODIFIED_USEC);
                if (sec != pp_conf_mtime_sec || usec != pp_conf_mtime_usec) {
                    pp_conf_mtime_sec = sec;
                    pp_conf_mtime_usec = usec;
                    user_config.load_from_pantheon_plus ();
                    apply_user_config_to_state ();
                }
            } catch (Error e) {
                // ignore
            }
        }

        private void reload_pantheon_plus_settings (bool redraw_if_visible) {
            record_settings_mtime ();
            user_config.load_from_pantheon_plus ();
            apply_user_config_to_state ();
            if (redraw_if_visible && popup != null && popup.visible) {
                popup.sync_from_state ();
            }
        }

        private void apply_user_config_to_state () {
            state.font_desc_str = user_config.font_desc;
            state.vertical_default = user_config.vertical_candidate_list;
            state.font_size_override = user_config.font_size_override;
            state.panel_scale = user_config.panel_scale;
            state.pad_x_override = user_config.pad_x_override;
            state.pad_y_override = user_config.pad_y_override;
            state.blur_enabled = user_config.blur_enabled;
        }

        public override void destroy () {
            if (settings_monitor != null) {
                settings_monitor.cancel ();
                settings_monitor = null;
            }
            if (tray_bridge != null) {
                tray_bridge.destroy ();
                tray_bridge = null;
            }
            if (dbus_service != null) {
                dbus_service.stop ();
                dbus_service = null;
            }
            if (popup != null) {
                if (actor_tracked) {
                    untrack_actor (popup);
                    actor_tracked = false;
                    update_region ();
                }
                popup.destroy ();
                popup = null;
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
        }

        private void on_popup_visibility_toggled (bool shown) {
            if (popup == null) {
                return;
            }
            if (shown && !actor_tracked) {
                track_actor (popup);
                actor_tracked = true;
                update_region ();
            } else if (!shown && actor_tracked) {
                untrack_actor (popup);
                actor_tracked = false;
                update_region ();
            }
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
                if (gnome_schema != null) {
                    has_gnome_color_scheme = gnome_schema.has_key ("color-scheme");
                    has_gnome_text_scaling = gnome_schema.has_key ("text-scaling-factor");
                    has_gnome_gtk_theme = gnome_schema.has_key ("gtk-theme");
                    has_gnome_accent_color = gnome_schema.has_key ("accent-color");
                    if (has_gnome_color_scheme || has_gnome_text_scaling || has_gnome_gtk_theme || has_gnome_accent_color) {
                        gnome_iface_settings = new GLib.Settings ("org.gnome.desktop.interface");
                        if (has_gnome_color_scheme) {
                            gnome_iface_settings.changed["color-scheme"].connect (refresh_color_scheme);
                        }
                        if (has_gnome_text_scaling) {
                            gnome_iface_settings.changed["text-scaling-factor"].connect (refresh_text_scaling);
                        }
                        if (has_gnome_gtk_theme) {
                            gnome_iface_settings.changed["gtk-theme"].connect (refresh_accent_color);
                        }
                        if (has_gnome_accent_color) {
                            gnome_iface_settings.changed["accent-color"].connect (refresh_accent_color);
                        }
                    }
                }
            }

            unowned var style_mgr = Gala.Drawing.StyleManager.get_instance ();
            style_notify_id = style_mgr.notify["prefers-color-scheme"].connect (refresh_color_scheme);
            accent_notify_id = style_mgr.notify["theme-accent-color"].connect (refresh_accent_color);
            refresh_color_scheme ();
            refresh_accent_color ();
            refresh_text_scaling ();
        }

        private void refresh_text_scaling () {
            double factor = 1.0;
            if (gnome_iface_settings != null && has_gnome_text_scaling) {
                double val = gnome_iface_settings.get_double ("text-scaling-factor");
                if (val > 0.0) {
                    factor = val.clamp (0.5, 3.0);
                }
            }
            if (Math.fabs (state.text_scaling_factor - factor) > 0.001) {
                state.text_scaling_factor = factor;
                if (popup != null && popup.visible) {
                    popup.sync_from_state ();
                }
            }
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
            if (gnome_iface_settings != null && has_gnome_color_scheme) {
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
            if (state.dark_mode != dark) {
                state.dark_mode = dark;
                if (popup != null) {
                    popup.redraw_only ();
                }
            }
        }

        private void refresh_accent_color () {
            var ac = Gala.Drawing.StyleManager.get_instance ().theme_accent_color;
            var pal = PantheonPlus.AccentPalette.resolve_from_settings (
                gnome_iface_settings,
                ac.red, ac.green, ac.blue
            );
            var prev = state.accent;
            if (prev.c500 != pal.c500 || prev.c300 != pal.c300 || prev.c700 != pal.c700 || prev.c900 != pal.c900) {
                state.accent = pal;
                if (popup != null) {
                    popup.redraw_only ();
                }
            }
        }
    }
}

public Gala.PluginInfo register_plugin () {
    return Gala.PluginInfo () {
        name = "Kimpanel",
        author = "Milo / Pantheon Tools",
        plugin_type = typeof (GalaKimpanel.Plugin),
        provides = Gala.PluginFunction.ADDITION,
        load_priority = Gala.LoadPriority.DEFERRED
    };
}
