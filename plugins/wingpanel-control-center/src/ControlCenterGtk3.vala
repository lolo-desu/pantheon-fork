/*
 * ControlCenterGtk3.vala — Pantheon 8 native tactile light-skeuomorphic unified
 * Control Center indicator for GTK3 Wingpanel (8.0.x / X11).
 *
 * Full feature & visual parity with ControlCenterGtk4.vala:
 *   - 3-icon merged top-bar cluster (Network + Volume + Control), scroll volume (±5%),
 *     middle-click mute without opening popover, anti-rebound suppression of sound,
 *     network & quick-settings while keeping independent bluetooth & notifications.
 *   - Restrained dynamic @accent_color active squares, neutral tactile light-skeuomorphic tiles/circular domes, native untouched
 *     Gtk.Scale, borderless lists, 38x38 cover-cropped album art, 4 smooth Gtk.Stack
 *     subpages (network, sound, caffeine, power), and zero-idle-CPU Cairo vector icons.
 * SPDX-License-Identifier: MIT
 */

namespace PantheonControlCenter {

    private const string CC_CSS_GTK3 = """
.pcc-panel-cluster {
    padding: 0 2px;
}

.pcc-root {
    padding: 12px 14px 12px 14px;
    background-color: transparent;
}

/* Tactile Pantheon 8 Light-Skeuomorphic Buttons */
button.pcc-sq-tile,
button.pcc-vol-sq,
button.pcc-circ-btn,
button.pcc-media-play-btn,
.pcc-net-emblem {
    background-image: linear-gradient(to bottom, #ffffff, #eceef1);
    background-color: #f4f5f7;
    border: 1px solid rgba(0, 0, 0, 0.16);
    box-shadow:
        inset 0 1px 0 rgba(255, 255, 255, 0.92),
        0 1px 2px rgba(0, 0, 0, 0.08);
    color: #2e2e2e;
    transition: background-image 120ms ease, background-color 120ms ease,
                box-shadow 120ms ease, border-color 120ms ease;
}

button.pcc-sq-tile:hover,
button.pcc-vol-sq:hover,
button.pcc-circ-btn:hover,
button.pcc-media-play-btn:hover {
    background-image: linear-gradient(to bottom, #ffffff, #e3e6eb);
}

button.pcc-sq-tile:active,
button.pcc-vol-sq:active,
button.pcc-circ-btn:active,
button.pcc-media-play-btn:active {
    background-image: linear-gradient(to bottom, #dfe2e7, #e8ebef);
    box-shadow: inset 0 1px 2px rgba(0, 0, 0, 0.14);
}

/* Dark theme neutral tactile matte buttons */
.pcc-dark button.pcc-sq-tile,
.pcc-dark button.pcc-vol-sq,
.pcc-dark button.pcc-circ-btn,
.pcc-dark button.pcc-media-play-btn,
.pcc-dark .pcc-net-emblem {
    background-image: linear-gradient(to bottom, #575757, #4a4a4a);
    background-color: #505050;
    border: 1px solid rgba(0, 0, 0, 0.34);
    box-shadow:
        inset 0 1px 0 rgba(255, 255, 255, 0.10),
        0 1px 2px rgba(0, 0, 0, 0.24);
    color: #f0f0f0;
}

.pcc-dark button.pcc-sq-tile:hover,
.pcc-dark button.pcc-vol-sq:hover,
.pcc-dark button.pcc-circ-btn:hover,
.pcc-dark button.pcc-media-play-btn:hover {
    background-image: linear-gradient(to bottom, #616161, #535353);
}

.pcc-dark button.pcc-sq-tile:active,
.pcc-dark button.pcc-vol-sq:active,
.pcc-dark button.pcc-circ-btn:active,
.pcc-dark button.pcc-media-play-btn:active {
    background-image: linear-gradient(to bottom, #424242, #494949);
    box-shadow: inset 0 1px 2px rgba(0, 0, 0, 0.32);
}

/* Active restrained accent state (follows Pantheon @accent_color — zero neon!) */
button.pcc-sq-tile.pcc-active,
button.pcc-vol-sq.pcc-active,
.pcc-net-emblem.pcc-active {
    background-image: linear-gradient(to bottom, mix(@accent_color_500, white, 0.14), shade(@accent_color_500, 0.90));
    background-color: @accent_color_500;
    border: 1px solid alpha(@accent_color_900, 0.42);
    box-shadow:
        inset 0 1px 0 rgba(255, 255, 255, 0.30),
        0 1px 2px rgba(0, 0, 0, 0.14);
    color: #ffffff;
}

button.pcc-sq-tile.pcc-active:hover,
button.pcc-vol-sq.pcc-active:hover {
    background-image: linear-gradient(to bottom, mix(@accent_color_500, white, 0.20), shade(@accent_color_500, 0.96));
}

button.pcc-sq-tile.pcc-active:active,
button.pcc-vol-sq.pcc-active:active {
    background-image: linear-gradient(to bottom, shade(@accent_color_500, 0.84), shade(@accent_color_500, 0.92));
    box-shadow: inset 0 1px 2px rgba(0, 0, 0, 0.24);
}

.pcc-dark button.pcc-sq-tile.pcc-active,
.pcc-dark button.pcc-vol-sq.pcc-active,
.pcc-dark .pcc-net-emblem.pcc-active {
    background-image: linear-gradient(to bottom, mix(@accent_color_500, #555a60, 0.22), shade(mix(@accent_color_500, #4a4e54, 0.25), 0.86));
    background-color: mix(@accent_color_500, #50545a, 0.22);
    border: 1px solid rgba(0, 0, 0, 0.40);
    box-shadow:
        inset 0 1px 0 rgba(255, 255, 255, 0.20),
        0 1px 2px rgba(0, 0, 0, 0.30);
    color: #ffffff;
}

.pcc-dark button.pcc-sq-tile.pcc-active:hover,
.pcc-dark button.pcc-vol-sq.pcc-active:hover {
    background-image: linear-gradient(to bottom, mix(@accent_color_500, #666c73, 0.20), mix(@accent_color_500, #4f545a, 0.24));
}

.pcc-dark button.pcc-sq-tile.pcc-active:active,
.pcc-dark button.pcc-vol-sq.pcc-active:active {
    background-image: linear-gradient(to bottom, shade(mix(@accent_color_500, #4a4e54, 0.25), 0.78), shade(mix(@accent_color_500, #4a4e54, 0.25), 0.88));
    box-shadow: inset 0 1px 2px rgba(0, 0, 0, 0.32);
}

/* Geometry of tactile buttons */
button.pcc-sq-tile {
    min-width: 48px;
    min-height: 48px;
    border-radius: 12px;
    padding: 0;
}

button.pcc-vol-sq {
    min-width: 38px;
    min-height: 38px;
    border-radius: 10px;
    padding: 0;
}

.pcc-net-emblem {
    min-width: 34px;
    min-height: 34px;
    border-radius: 9px;
}

button.pcc-circ-btn {
    min-width: 36px;
    min-height: 36px;
    border-radius: 999px;
    padding: 0;
}

button.pcc-media-play-btn {
    min-width: 30px;
    min-height: 30px;
    border-radius: 999px;
    padding: 0;
}

/* Small clickable caption under Caffeine square tile */
button.flat.pcc-tile-sublink {
    border-radius: 5px;
    padding: 1px 4px;
    min-height: 0;
    min-width: 0;
    border: none;
    box-shadow: none;
    background-image: none;
    background-color: transparent;
}

button.flat.pcc-tile-sublink:hover {
    background-color: alpha(@text_color, 0.08);
}

/* Borderless native menu / list rows */
button.flat.pcc-row-btn {
    border-radius: 6px;
    padding: 5px 8px;
    min-height: 28px;
    margin: 0;
    border: none;
    box-shadow: none;
    background-image: none;
    background-color: transparent;
}

button.flat.pcc-row-btn:hover {
    background-color: alpha(@text_color, 0.08);
}

button.flat.pcc-row-btn:active {
    background-color: alpha(@text_color, 0.12);
}

button.flat.pcc-row-btn.pcc-destructive:hover {
    background-color: alpha(#d63626, 0.15);
    color: #e65555;
}

/* Minimal flat icon buttons */
button.flat.pcc-icon-btn {
    border-radius: 6px;
    min-width: 26px;
    min-height: 26px;
    padding: 0;
    border: none;
    box-shadow: none;
    background-image: none;
    background-color: transparent;
}

button.flat.pcc-icon-btn:hover {
    background-color: alpha(@text_color, 0.085);
}

button.flat.pcc-icon-btn.muted {
    opacity: 0.55;
}

/* Small secondary action button */
button.pcc-subtle-btn {
    border-radius: 6px;
    padding: 3px 9px;
    min-height: 24px;
    font-size: 11.5px;
    background-image: linear-gradient(to bottom, #ffffff, #eceef1);
    border: 1px solid rgba(0, 0, 0, 0.15);
    box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.85), 0 1px 1px rgba(0, 0, 0, 0.06);
}

.pcc-dark button.pcc-subtle-btn {
    background-image: linear-gradient(to bottom, #545454, #474747);
    border: 1px solid rgba(0, 0, 0, 0.34);
    box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.10), 0 1px 1px rgba(0, 0, 0, 0.22);
}

/* Typography */
.pcc-title {
    font-weight: 600;
    font-size: 12.5px;
}

.pcc-tile-lbl {
    font-size: 11.5px;
    font-weight: 500;
    opacity: 0.90;
}

.pcc-page-title {
    font-weight: 700;
    font-size: 13px;
}

.pcc-sub {
    font-size: 11px;
    opacity: 0.65;
}

.pcc-section-lbl {
    font-weight: 600;
    font-size: 11px;
    opacity: 0.62;
    margin-top: 2px;
    margin-bottom: 1px;
    margin-left: 2px;
}

.pcc-percent {
    font-size: 11.5px;
    opacity: 0.72;
}

.pcc-badge {
    border-radius: 999px;
    padding: 1px 7px;
    font-size: 10.5px;
    font-weight: 500;
    background-color: alpha(@text_color, 0.10);
    color: alpha(@text_color, 0.85);
}

.pcc-error-lbl {
    border-radius: 6px;
    padding: 5px 8px;
    font-size: 11.5px;
    background-color: alpha(#d63626, 0.14);
    color: #e65555;
}

scale.pcc-native-scale {
    padding-top: 4px;
    padding-bottom: 4px;
}

.pcc-media-row {
    border-radius: 7px;
    padding: 4px 4px;
}

.pcc-art-frame {
    border-radius: 7px;
    background-color: alpha(@text_color, 0.08);
    border: 1px solid rgba(0, 0, 0, 0.18);
    min-width: 38px;
    min-height: 38px;
}

.pcc-dark .pcc-art-frame {
    border: 1px solid rgba(0, 0, 0, 0.42);
}

.pcc-app-row {
    padding: 3px 2px;
}

.pcc-pw-box {
    border-radius: 7px;
    background-color: alpha(@text_color, 0.05);
    border: 1px solid alpha(@text_color, 0.12);
    padding: 8px;
    margin-top: 2px;
    margin-bottom: 4px;
}

.pcc-check-icon {
    color: @accent_color_700;
}

.pcc-dark .pcc-check-icon {
    color: mix(@accent_color_300, white, 0.15);
}

.pcc-root separator.horizontal {
    margin-top: 2px;
    margin-bottom: 2px;
}
""";

    private static void add_cls (Gtk.Widget w, string cls) {
        w.get_style_context ().add_class (cls);
    }

    private static void rem_cls (Gtk.Widget w, string cls) {
        w.get_style_context ().remove_class (cls);
    }

    private static void set_active_cls (Gtk.Widget w, bool active) {
        if (active) {
            add_cls (w, "pcc-active");
        } else {
            rem_cls (w, "pcc-active");
        }
    }

    private static void clear_box (Gtk.Box box) {
        foreach (unowned Gtk.Widget ch in box.get_children ()) {
            box.remove (ch);
        }
    }

    private class CoverArtWidget : Gtk.DrawingArea {
        private Gdk.Pixbuf? pixbuf = null;
        private int art_size;

        public CoverArtWidget (int size = 38) {
            this.art_size = size;
            set_size_request (size, size);
            hexpand = false;
            vexpand = false;
            halign = Gtk.Align.CENTER;
            valign = Gtk.Align.CENTER;
            draw.connect (on_draw);
        }

        public bool load_file (string path) {
            try {
                var raw = new Gdk.Pixbuf.from_file (path);
                int rw = raw.get_width ();
                int rh = raw.get_height ();
                if (rw <= 0 || rh <= 0) {
                    pixbuf = null;
                    queue_draw ();
                    return false;
                }
                int side = int.min (rw, rh);
                int ox = (rw - side) / 2;
                int oy = (rh - side) / 2;
                var cropped = new Gdk.Pixbuf.subpixbuf (raw, ox, oy, side, side);
                int target_px = art_size * 2;
                pixbuf = cropped.scale_simple (target_px, target_px, Gdk.InterpType.BILINEAR);
                queue_draw ();
                return (pixbuf != null);
            } catch (Error e) {
                pixbuf = null;
                queue_draw ();
                return false;
            }
        }

        private bool on_draw (Cairo.Context cr) {
            int width = get_allocated_width ();
            int height = get_allocated_height ();
            if (pixbuf == null || width <= 0 || height <= 0) {
                return false;
            }
            double r = 6.0;
            cr.save ();
            cr.new_sub_path ();
            cr.arc (width - r, r, r, -Math.PI_2, 0.0);
            cr.arc (width - r, height - r, r, 0.0, Math.PI_2);
            cr.arc (r, height - r, r, Math.PI_2, Math.PI);
            cr.arc (r, r, r, Math.PI, 1.5 * Math.PI);
            cr.close_path ();
            cr.clip ();

            double sx = (double) width / (double) pixbuf.get_width ();
            double sy = (double) height / (double) pixbuf.get_height ();
            cr.scale (sx, sy);
            Gdk.cairo_set_source_pixbuf (cr, pixbuf, 0.0, 0.0);
            cr.paint ();
            cr.restore ();
            return false;
        }
    }

    private class AppMixerRow : Gtk.Box {
        public uint32 stream_index { get; private set; }
        private unowned AudioBackend audio;

        private Gtk.Button mute_btn;
        private Gtk.Image app_icon;
        private Gtk.Label name_lbl;
        private Gtk.Label pct_lbl;
        private Gtk.Adjustment adj;
        private Gtk.Scale scale;
        private bool updating = false;
        private bool is_muted = false;
        private GLib.Icon? last_gicon = null;
        private string last_icon_name = "";

        public AppMixerRow (AppAudioStream stream, AudioBackend audio) {
            Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 8);
            this.stream_index = stream.index;
            this.audio = audio;

            add_cls (this, "pcc-app-row");
            hexpand = true;

            app_icon = new Gtk.Image ();
            app_icon.pixel_size = 18;

            mute_btn = new Gtk.Button ();
            mute_btn.valign = Gtk.Align.CENTER;
            mute_btn.margin_bottom = 2;
            mute_btn.add (app_icon);
            add_cls (mute_btn, "flat");
            add_cls (mute_btn, "pcc-icon-btn");
            mute_btn.clicked.connect (() => {
                if (updating) return;
                bool next_mute = !is_muted;
                is_muted = next_mute;
                apply_mute_visuals (next_mute);
                audio.set_app_stream_mute (stream_index, next_mute);
            });

            name_lbl = new Gtk.Label (stream.app_name);
            name_lbl.xalign = 0.0f;
            name_lbl.hexpand = true;
            name_lbl.ellipsize = Pango.EllipsizeMode.END;
            name_lbl.max_width_chars = 16;
            add_cls (name_lbl, "pcc-title");

            pct_lbl = new Gtk.Label ("100%");
            pct_lbl.xalign = 1.0f;
            pct_lbl.width_chars = 4;
            add_cls (pct_lbl, "pcc-percent");

            var hdr = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            hdr.hexpand = true;
            hdr.pack_start (name_lbl, true, true, 0);
            hdr.pack_end (pct_lbl, false, false, 0);

            adj = new Gtk.Adjustment (
                stream.volume.clamp (0.0, AudioBackend.ABS_MAX_VOLUME),
                0.0,
                AudioBackend.ABS_MAX_VOLUME,
                0.01,
                0.05,
                0.0
            );
            scale = new Gtk.Scale (Gtk.Orientation.HORIZONTAL, adj);
            scale.draw_value = false;
            scale.hexpand = true;
            add_cls (scale, "pcc-native-scale");
            scale.add_mark (1.0, Gtk.PositionType.BOTTOM, null);

            adj.value_changed.connect (() => {
                if (updating) return;
                double v = adj.value.clamp (0.0, AudioBackend.ABS_MAX_VOLUME);
                pct_lbl.label = "%d%%".printf ((int) Math.round (v * 100.0));
                audio.set_app_stream_volume (stream_index, v);
            });

            var right = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            right.hexpand = true;
            right.valign = Gtk.Align.CENTER;
            right.pack_start (hdr, false, false, 0);
            right.pack_start (scale, false, false, 0);

            pack_start (mute_btn, false, false, 0);
            pack_start (right, true, true, 0);

            update_from_stream (stream);
            show_all ();
        }

        private void apply_mute_visuals (bool muted) {
            scale.sensitive = !muted;
            pct_lbl.opacity = muted ? 0.42 : 0.72;
            if (muted) {
                app_icon.set_from_icon_name ("audio-volume-muted-symbolic", Gtk.IconSize.MENU);
                add_cls (mute_btn, "muted");
                mute_btn.tooltip_text = "取消静音";
            } else {
                if (last_gicon != null) {
                    app_icon.set_from_gicon (last_gicon, Gtk.IconSize.MENU);
                } else {
                    app_icon.set_from_icon_name (
                        last_icon_name.length > 0 ? last_icon_name : "audio-x-generic-symbolic",
                        Gtk.IconSize.MENU
                    );
                }
                rem_cls (mute_btn, "muted");
                mute_btn.tooltip_text = "静音";
            }
        }

        public void update_from_stream (AppAudioStream stream) {
            updating = true;
            name_lbl.label = stream.app_name;
            if (stream.media_name.length > 0 && stream.media_name != stream.app_name) {
                tooltip_text = "%s — %s".printf (stream.app_name, stream.media_name);
            } else {
                tooltip_text = stream.app_name;
            }
            last_gicon = stream.gicon;
            last_icon_name = stream.icon_name;
            is_muted = stream.muted;
            apply_mute_visuals (stream.muted);
            opacity = stream.corked ? 0.68 : 1.0;

            double target = stream.volume.clamp (0.0, AudioBackend.ABS_MAX_VOLUME);
            if ((adj.value - target).abs () > 0.008) {
                adj.value = target;
            }
            pct_lbl.label = "%d%%".printf ((int) Math.round (target * 100.0));
            updating = false;
        }
    }

    public class ControlCenterIndicator : Wingpanel.Indicator {
        private const string[] SUPPRESSED_CODES = {
            "sound",
            "network",
            "quick-settings"
        };

        private SystemBackend sys;
        private AudioBackend audio;
        private NetworkBackend net;
        private Gtk.CssProvider css_provider;

        // Top-bar 3-icon merged cluster
        private Gtk.EventBox panel_event_box;
        private Gtk.Box panel_box;
        private DynamicNetworkIcon panel_net_icon;
        private DynamicVolumeIcon panel_vol_icon;
        private DynamicControlIcon panel_cc_icon;
        private double scroll_accum = 0.0;

        // Anti-rebound indicator suppression state
        private Gee.HashMap<Wingpanel.Indicator, bool> natural_visible;
        private Gee.HashMap<Wingpanel.Indicator, ulong> vis_handlers;
        private bool suppressing_now = false;

        // Popover root & stack
        private Gtk.Box? root_box = null;
        private Gtk.Stack? stack = null;
        private bool popover_open = false;
        private bool syncing_ui = false;

        // Main page widgets
        private Gtk.Box main_net_emblem;
        private DynamicNetworkIcon main_net_icon;
        private Gtk.Label main_net_title;
        private Gtk.Label main_net_sub;
        private Gtk.Switch main_wifi_sw;
        private Gtk.Label main_net_status_lbl;

        private Gtk.Button dark_tile;
        private DynamicDarkModeIcon dark_tile_icon;

        private Gtk.Button night_tile;
        private DynamicNightLightIcon night_tile_icon;

        private Gtk.Button dnd_tile;
        private DynamicDndIcon dnd_tile_icon;

        private Gtk.Button caff_tile;
        private DynamicCaffeineIcon caff_tile_icon;
        private Gtk.Label caff_tile_lbl;

        private DynamicVolumeIcon main_vol_icon;
        private Gtk.Button main_mute_btn;
        private Gtk.Adjustment main_vol_adj;
        private Gtk.Scale main_vol_scale;
        private Gtk.Label main_vol_pct;
        private double last_vol_upper = 1.0;

        private Gtk.Label audio_summary_dev_lbl;
        private Gtk.Label audio_summary_badge;

        private Gtk.Box media_box;
        private Gtk.Box media_art_frame;
        private CoverArtWidget media_art_pic;
        private Gtk.Image media_art_fallback;
        private Gtk.Label media_title_lbl;
        private Gtk.Label media_artist_lbl;
        private Gtk.Image media_play_icon;
        private string last_art_url = "";

        // Network subpage widgets
        private DynamicRefreshIcon net_refresh_icon;
        private Gtk.Button net_scan_btn;
        private Gtk.Switch net_sub_wifi_sw;
        private Gtk.Label net_error_lbl;
        private Gtk.Box net_eth_row;
        private Gtk.Box net_eth_emblem;
        private Gtk.Label net_eth_title;
        private Gtk.Label net_eth_sub;
        private Gtk.Button net_eth_action_btn;
        private Gtk.Box net_wifi_list_box;
        private string expanded_pw_ssid = "";

        // Sound subpage widgets
        private Gtk.Box sound_devices_box;
        private Gtk.Box sound_apps_box;
        private Gtk.Label sound_apps_empty_lbl;
        private Gee.HashMap<uint32, AppMixerRow> app_mixer_rows;
        private Gtk.Box sound_input_section;
        private Gtk.Button sound_mic_mute_btn;
        private Gtk.Image sound_mic_icon;
        private Gtk.Label sound_mic_name_lbl;
        private Gtk.Scale sound_mic_scale;
        private Gtk.Label sound_mic_pct;

        // Caffeine subpage widgets
        private Gtk.Switch caff_sub_sw;
        private Gtk.Label caff_sub_status_lbl;
        private Gee.HashMap<int, Gtk.Image> caff_dur_checks;
        private Gee.HashMap<string, Gtk.Image> caff_mode_checks;

        public ControlCenterIndicator () {
            // Wingpanel.Indicator.SESSION places our 3-icon merged cluster in the right system area
            // on stock GTK3 Wingpanel 8.0.4 (never mixed into left third-party tray icons).
            Object (code_name: Wingpanel.Indicator.SESSION);
        }

        construct {
            natural_visible = new Gee.HashMap<Wingpanel.Indicator, bool> ();
            vis_handlers = new Gee.HashMap<Wingpanel.Indicator, ulong> ();
            app_mixer_rows = new Gee.HashMap<uint32, AppMixerRow> ();
            caff_dur_checks = new Gee.HashMap<int, Gtk.Image> ();
            caff_mode_checks = new Gee.HashMap<string, Gtk.Image> ();

            sys = new SystemBackend ();
            audio = new AudioBackend ();
            net = new NetworkBackend ();

            css_provider = new Gtk.CssProvider ();
            try {
                css_provider.load_from_data (CC_CSS_GTK3, -1);
                var screen = Gdk.Screen.get_default ();
                if (screen != null) {
                    Gtk.StyleContext.add_provider_for_screen (
                        screen,
                        css_provider,
                        Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 5
                    );
                }
            } catch (Error e) {
                warning ("wingpanel-control-center: CSS load failed: %s", e.message);
            }

            var gtk_settings = Gtk.Settings.get_default ();
            if (gtk_settings != null) {
                gtk_settings.notify["gtk-theme-name"].connect (sync_theme_class);
                gtk_settings.notify["gtk-application-prefer-dark-theme"].connect (sync_theme_class);
            }

            build_panel_cluster ();

            visible = sys.control_center_enabled;
            install_indicator_suppressor ();

            sys.config_changed.connect (() => {
                visible = sys.control_center_enabled;
                apply_suppression_state ();
            });

            sys.state_updated.connect (() => {
                sync_panel_icons ();
                sync_system_ui ();
            });
            sys.media_updated.connect (sync_media_ui);
            sys.caffeine_updated.connect (() => {
                sync_panel_icons ();
                sync_caffeine_ui ();
            });

            audio.state_changed.connect (sync_audio_ui);
            audio.devices_changed.connect (sync_sound_devices_ui);
            audio.streams_changed.connect (sync_app_mixer_ui);

            net.state_changed.connect (sync_network_ui);
            net.networks_changed.connect (rebuild_wifi_list_ui);
            net.error_occurred.connect ((msg) => {
                if (net_error_lbl != null) {
                    net_error_lbl.label = msg;
                    net_error_lbl.visible = true;
                }
            });

            sync_panel_icons ();
        }

        private void sync_theme_class () {
            if (root_box == null) {
                return;
            }
            var ctx = root_box.get_style_context ();
            var fg = ctx.get_color (ctx.get_state ());
            double luma = 0.299 * fg.red + 0.587 * fg.green + 0.114 * fg.blue;
            bool is_dark = (luma > 0.5) || sys.dark_mode;
            var gtk_settings = Gtk.Settings.get_default ();
            if (gtk_settings != null && gtk_settings.gtk_application_prefer_dark_theme) {
                is_dark = true;
            }
            if (is_dark) {
                add_cls (root_box, "pcc-dark");
            } else {
                rem_cls (root_box, "pcc-dark");
            }
        }

        // =====================================================================
        // Top-Bar 3-Icon Merged Cluster (Network + Volume + Control)
        // =====================================================================

        private void build_panel_cluster () {
            panel_event_box = new Gtk.EventBox ();
            panel_event_box.visible_window = false;
            panel_event_box.above_child = false;
            panel_event_box.add_events (
                Gdk.EventMask.SCROLL_MASK |
                Gdk.EventMask.SMOOTH_SCROLL_MASK |
                Gdk.EventMask.BUTTON_PRESS_MASK
            );

            panel_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            panel_box.valign = Gtk.Align.CENTER;
            add_cls (panel_box, "pcc-panel-cluster");

            panel_net_icon = new DynamicNetworkIcon (18);
            panel_vol_icon = new DynamicVolumeIcon (18);
            panel_cc_icon = new DynamicControlIcon (18);

            panel_box.pack_start (panel_net_icon, false, false, 0);
            panel_box.pack_start (panel_vol_icon, false, false, 0);
            panel_box.pack_start (panel_cc_icon, false, false, 0);
            panel_event_box.add (panel_box);

            // Scroll on panel cluster adjusts master volume (±5%)
            panel_event_box.scroll_event.connect ((ev) => {
                if (ev.direction == Gdk.ScrollDirection.UP) {
                    audio.step_volume (0.05);
                    scroll_accum = 0.0;
                    return true;
                } else if (ev.direction == Gdk.ScrollDirection.DOWN) {
                    audio.step_volume (-0.05);
                    scroll_accum = 0.0;
                    return true;
                } else if (ev.direction == Gdk.ScrollDirection.SMOOTH) {
                    double dx, dy;
                    if (ev.get_scroll_deltas (out dx, out dy)) {
                        if (dy.abs () >= 0.8) {
                            audio.step_volume (dy < 0 ? 0.05 : -0.05);
                            scroll_accum = 0.0;
                        } else {
                            scroll_accum += dy;
                            if (scroll_accum <= -0.5) {
                                audio.step_volume (0.05);
                                scroll_accum = 0.0;
                            } else if (scroll_accum >= 0.5) {
                                audio.step_volume (-0.05);
                                scroll_accum = 0.0;
                            }
                        }
                        return true;
                    }
                }
                return false;
            });

            // Middle-click toggles mute without opening popover
            panel_event_box.button_press_event.connect ((ev) => {
                if (ev.button == 2) {
                    audio.toggle_mute ();
                    return true;
                }
                return false;
            });

            panel_event_box.show_all ();
        }

        private void sync_panel_icons () {
            panel_net_icon.set_state (net.primary_type, net.wifi_strength);
            panel_vol_icon.set_state (audio.volume, audio.muted);
            panel_cc_icon.set_active_state (sys.night_light || sys.dnd_enabled || sys.caffeine_active);
            int vol_pct = (int) Math.round (audio.volume * 100.0);
            panel_event_box.tooltip_text = "%s · 音量 %s".printf (
                net.primary_title,
                audio.muted ? "已静音" : "%d%%".printf (vol_pct)
            );
        }

        // =====================================================================
        // Anti-Rebound Indicator Suppressor (sound, network, quick-settings ONLY)
        // =====================================================================

        private static bool is_suppressed_target (string? code) {
            if (code == null) {
                return false;
            }
            foreach (unowned string target in SUPPRESSED_CODES) {
                if (code == target) {
                    return true;
                }
            }
            return false;
        }

        private void install_indicator_suppressor () {
            var mgr = Wingpanel.IndicatorManager.get_default ();

            foreach (var ind in mgr.get_indicators ()) {
                track_indicator_if_target (ind);
            }
            apply_suppression_state ();

            mgr.indicator_added.connect ((ind) => {
                track_indicator_if_target (ind);
                Idle.add (() => {
                    apply_suppression_state ();
                    return Source.REMOVE;
                });
            });

            mgr.indicator_removed.connect ((ind) => {
                untrack_indicator (ind);
            });

            Timeout.add (350, () => {
                foreach (var ind in mgr.get_indicators ()) {
                    track_indicator_if_target (ind);
                }
                apply_suppression_state ();
                return Source.REMOVE;
            });
        }

        private void track_indicator_if_target (Wingpanel.Indicator ind) {
            if (ind == this || !is_suppressed_target (ind.code_name)) {
                return;
            }
            if (natural_visible.has_key (ind)) {
                return;
            }
            natural_visible[ind] = ind.visible;

            ulong hid = ind.notify["visible"].connect (() => {
                if (suppressing_now) {
                    return;
                }
                natural_visible[ind] = ind.visible;
                if (sys.control_center_enabled && ind.visible) {
                    suppressing_now = true;
                    ind.visible = false;
                    suppressing_now = false;
                }
            });
            vis_handlers[ind] = hid;
        }

        private void untrack_indicator (Wingpanel.Indicator ind) {
            if (vis_handlers.has_key (ind)) {
                ulong hid = vis_handlers[ind];
                if (hid != 0) {
                    SignalHandler.disconnect (ind, hid);
                }
                vis_handlers.unset (ind);
            }
            natural_visible.unset (ind);
        }

        private void apply_suppression_state () {
            suppressing_now = true;
            foreach (var entry in natural_visible.entries) {
                var ind = entry.key;
                bool want = sys.control_center_enabled ? false : entry.value;
                if (ind.visible != want) {
                    ind.visible = want;
                }
            }
            suppressing_now = false;
        }

        // =====================================================================
        // Wingpanel.Indicator Overrides
        // =====================================================================

        public override Gtk.Widget get_display_widget () {
            return panel_event_box;
        }

        public override Gtk.Widget? get_widget () {
            if (root_box != null) {
                return root_box;
            }

            root_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            root_box.width_request = 320;
            add_cls (root_box, "pcc-root");
            root_box.map.connect (sync_theme_class);
            root_box.realize.connect (sync_theme_class);

            stack = new Gtk.Stack ();
            stack.hhomogeneous = true;
            stack.vhomogeneous = false;
            stack.interpolate_size = true;
            stack.transition_type = Gtk.StackTransitionType.SLIDE_LEFT_RIGHT;
            stack.transition_duration = 190;

            stack.add_named (build_main_page (), "main");
            stack.add_named (build_network_page (), "network");
            stack.add_named (build_sound_page (), "sound");
            stack.add_named (build_caffeine_page (), "caffeine");
            stack.add_named (build_power_page (), "power");

            stack.visible_child_name = "main";
            root_box.pack_start (stack, true, true, 0);

            root_box.show_all ();
            sync_theme_class ();
            sync_all_ui ();
            return root_box;
        }

        public override void opened () {
            popover_open = true;
            panel_cc_icon.set_open (true);
            if (stack != null) {
                stack.set_visible_child_full ("main", Gtk.StackTransitionType.NONE);
            }
            if (caff_tile_icon != null) {
                caff_tile_icon.set_animation_allowed (true);
            }
            expanded_pw_ssid = "";
            if (net_error_lbl != null) {
                net_error_lbl.visible = false;
            }
            sync_theme_class ();
            sys.refresh_all ();
            sync_all_ui ();
        }

        public override void closed () {
            popover_open = false;
            panel_cc_icon.set_open (false);
            if (caff_tile_icon != null) {
                caff_tile_icon.set_animation_allowed (false);
            }
            if (net_refresh_icon != null) {
                net_refresh_icon.stop_animation (false);
            }
            expanded_pw_ssid = "";
        }

        // =====================================================================
        // Page Builders (Pantheon 8 Native + Tactile Light-Skeuomorphic)
        // =====================================================================

        private Gtk.Widget build_main_page () {
            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);

            // 1. Borderless Native Network Header Row
            var net_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);

            var net_left_btn = new Gtk.Button ();
            net_left_btn.hexpand = true;
            add_cls (net_left_btn, "flat");
            add_cls (net_left_btn, "pcc-row-btn");

            var net_left_inner = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);

            main_net_emblem = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            main_net_emblem.set_size_request (34, 34);
            main_net_emblem.halign = Gtk.Align.START;
            main_net_emblem.valign = Gtk.Align.CENTER;
            add_cls (main_net_emblem, "pcc-net-emblem");
            main_net_icon = new DynamicNetworkIcon (17);
            main_net_emblem.pack_start (main_net_icon, true, true, 0);

            var net_txt_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1);
            net_txt_box.valign = Gtk.Align.CENTER;
            net_txt_box.hexpand = true;
            main_net_title = new Gtk.Label ("网络");
            main_net_title.xalign = 0.0f;
            main_net_title.ellipsize = Pango.EllipsizeMode.END;
            main_net_title.max_width_chars = 15;
            add_cls (main_net_title, "pcc-title");
            main_net_sub = new Gtk.Label ("正在初始化…");
            main_net_sub.xalign = 0.0f;
            main_net_sub.ellipsize = Pango.EllipsizeMode.END;
            main_net_sub.max_width_chars = 18;
            add_cls (main_net_sub, "pcc-sub");
            net_txt_box.pack_start (main_net_title, false, false, 0);
            net_txt_box.pack_start (main_net_sub, false, false, 0);

            net_left_inner.pack_start (main_net_emblem, false, false, 0);
            net_left_inner.pack_start (net_txt_box, true, true, 0);
            net_left_btn.add (net_left_inner);
            net_left_btn.clicked.connect (() => navigate_to ("network"));

            main_wifi_sw = new Gtk.Switch ();
            main_wifi_sw.valign = Gtk.Align.CENTER;
            main_wifi_sw.no_show_all = true;
            main_wifi_sw.tooltip_text = "开关 Wi-Fi";
            main_wifi_sw.notify["active"].connect (() => {
                if (!syncing_ui) {
                    net.apply_wifi_enabled (main_wifi_sw.active);
                }
            });

            main_net_status_lbl = new Gtk.Label ("");
            main_net_status_lbl.valign = Gtk.Align.CENTER;
            main_net_status_lbl.no_show_all = true;
            main_net_status_lbl.visible = false;
            add_cls (main_net_status_lbl, "pcc-sub");

            var net_chev_btn = make_chevron_btn ("管理网络");
            net_chev_btn.clicked.connect (() => navigate_to ("network"));

            net_row.pack_start (net_left_btn, true, true, 0);
            net_row.pack_start (main_wifi_sw, false, false, 0);
            net_row.pack_start (main_net_status_lbl, false, false, 0);
            net_row.pack_start (net_chev_btn, false, false, 0);
            page.pack_start (net_row, false, false, 0);

            // 2. Native Pantheon 8 Quick-Toggle Row (48x48 tactile rounded squares)
            var toggles_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
            toggles_row.homogeneous = true;
            toggles_row.margin_top = 2;
            toggles_row.margin_bottom = 2;

            dark_tile_icon = new DynamicDarkModeIcon (20);
            toggles_row.pack_start (make_square_tile_col (dark_tile_icon, "深色模式", "切换深色与浅色外观", out dark_tile), true, true, 0);
            dark_tile.clicked.connect (() => sys.toggle_dark_mode ());

            night_tile_icon = new DynamicNightLightIcon (20);
            toggles_row.pack_start (make_square_tile_col (night_tile_icon, "护眼模式", "开关护眼夜间暖色温", out night_tile), true, true, 0);
            night_tile.clicked.connect (() => sys.toggle_night_light ());

            dnd_tile_icon = new DynamicDndIcon (20);
            toggles_row.pack_start (make_square_tile_col (dnd_tile_icon, "勿扰专注", "暂停桌面通知提醒", out dnd_tile), true, true, 0);
            dnd_tile.clicked.connect (() => sys.toggle_dnd ());

            // Caffeine column
            var caff_col = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            caff_col.halign = Gtk.Align.CENTER;
            caff_tile_icon = new DynamicCaffeineIcon (20);
            caff_tile = new Gtk.Button ();
            caff_tile.halign = Gtk.Align.CENTER;
            caff_tile.tooltip_text = "开启/关闭咖啡因防熄屏";
            caff_tile.add (caff_tile_icon);
            add_cls (caff_tile, "pcc-sq-tile");
            caff_tile.clicked.connect (() => sys.toggle_caffeine ());

            var caff_sub_btn = new Gtk.Button ();
            caff_sub_btn.halign = Gtk.Align.CENTER;
            caff_sub_btn.tooltip_text = "咖啡因时长与模式";
            add_cls (caff_sub_btn, "flat");
            add_cls (caff_sub_btn, "pcc-tile-sublink");
            var caff_lbl_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 2);
            caff_lbl_row.halign = Gtk.Align.CENTER;
            caff_tile_lbl = new Gtk.Label ("咖啡因");
            caff_tile_lbl.ellipsize = Pango.EllipsizeMode.END;
            caff_tile_lbl.max_width_chars = 7;
            add_cls (caff_tile_lbl, "pcc-tile-lbl");
            var caff_mini_chev = new Gtk.Image.from_icon_name ("go-next-symbolic", Gtk.IconSize.MENU);
            caff_mini_chev.pixel_size = 11;
            caff_mini_chev.opacity = 0.65;
            caff_lbl_row.pack_start (caff_tile_lbl, false, false, 0);
            caff_lbl_row.pack_start (caff_mini_chev, false, false, 0);
            caff_sub_btn.add (caff_lbl_row);
            caff_sub_btn.clicked.connect (() => navigate_to ("caffeine"));

            caff_col.pack_start (caff_tile, false, false, 0);
            caff_col.pack_start (caff_sub_btn, false, false, 0);
            toggles_row.pack_start (caff_col, true, true, 0);

            page.pack_start (toggles_row, false, false, 0);

            // 3. Engraved Separator + Native libsound-inspired Audio Area
            page.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 0);

            var audio_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);

            // Master volume row
            var vol_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            main_vol_icon = new DynamicVolumeIcon (18);
            main_mute_btn = new Gtk.Button ();
            main_mute_btn.valign = Gtk.Align.CENTER;
            main_mute_btn.tooltip_text = "静音 / 取消静音";
            main_mute_btn.add (main_vol_icon);
            add_cls (main_mute_btn, "pcc-vol-sq");
            main_mute_btn.clicked.connect (() => audio.toggle_mute ());

            main_vol_adj = new Gtk.Adjustment (0.5, 0.0, 1.0, 0.01, 0.05, 0.0);
            main_vol_scale = new Gtk.Scale (Gtk.Orientation.HORIZONTAL, main_vol_adj);
            main_vol_scale.draw_value = false;
            main_vol_scale.hexpand = true;
            main_vol_scale.valign = Gtk.Align.CENTER;
            add_cls (main_vol_scale, "pcc-native-scale");
            main_vol_adj.value_changed.connect (() => {
                if (!syncing_ui) {
                    audio.set_volume_fraction (main_vol_adj.value);
                }
            });

            main_vol_pct = new Gtk.Label ("50%");
            main_vol_pct.width_chars = 4;
            main_vol_pct.xalign = 1.0f;
            main_vol_pct.valign = Gtk.Align.CENTER;
            add_cls (main_vol_pct, "pcc-percent");

            var sound_chev = make_chevron_btn ("输出设备与应用混音器");
            sound_chev.clicked.connect (() => navigate_to ("sound"));

            vol_row.pack_start (main_mute_btn, false, false, 0);
            vol_row.pack_start (main_vol_scale, true, true, 0);
            vol_row.pack_start (main_vol_pct, false, false, 0);
            vol_row.pack_start (sound_chev, false, false, 0);
            audio_box.pack_start (vol_row, false, false, 0);

            // Borderless native audio device & mixer entry row
            var sum_btn = new Gtk.Button ();
            sum_btn.hexpand = true;
            add_cls (sum_btn, "flat");
            add_cls (sum_btn, "pcc-row-btn");
            var sum_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var sum_ico = new Gtk.Image.from_icon_name ("audio-speakers-symbolic", Gtk.IconSize.MENU);
            sum_ico.pixel_size = 15;
            sum_ico.opacity = 0.72;
            audio_summary_dev_lbl = new Gtk.Label ("默认输出");
            audio_summary_dev_lbl.xalign = 0.0f;
            audio_summary_dev_lbl.hexpand = true;
            audio_summary_dev_lbl.ellipsize = Pango.EllipsizeMode.END;
            audio_summary_dev_lbl.max_width_chars = 20;
            add_cls (audio_summary_dev_lbl, "pcc-sub");

            audio_summary_badge = new Gtk.Label ("");
            audio_summary_badge.valign = Gtk.Align.CENTER;
            audio_summary_badge.no_show_all = true;
            audio_summary_badge.visible = false;
            add_cls (audio_summary_badge, "pcc-badge");

            sum_row.pack_start (sum_ico, false, false, 0);
            sum_row.pack_start (audio_summary_dev_lbl, true, true, 0);
            sum_row.pack_end (audio_summary_badge, false, false, 0);
            sum_btn.add (sum_row);
            sum_btn.clicked.connect (() => navigate_to ("sound"));
            audio_box.pack_start (sum_btn, false, false, 0);

            page.pack_start (audio_box, false, false, 0);

            // Borderless compact MPRIS Media Strip
            media_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            media_box.no_show_all = true;
            media_box.visible = false;
            add_cls (media_box, "pcc-media-row");

            media_art_frame = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            media_art_frame.set_size_request (38, 38);
            media_art_frame.halign = Gtk.Align.START;
            media_art_frame.valign = Gtk.Align.CENTER;
            add_cls (media_art_frame, "pcc-art-frame");

            media_art_pic = new CoverArtWidget (38);
            media_art_pic.no_show_all = true;
            media_art_pic.visible = false;
            media_art_fallback = new Gtk.Image.from_icon_name ("audio-x-generic-symbolic", Gtk.IconSize.LARGE_TOOLBAR);
            media_art_fallback.pixel_size = 20;
            media_art_fallback.set_size_request (38, 38);
            media_art_fallback.halign = Gtk.Align.CENTER;
            media_art_fallback.valign = Gtk.Align.CENTER;
            media_art_fallback.no_show_all = true;
            media_art_fallback.visible = true;
            media_art_frame.pack_start (media_art_pic, true, true, 0);
            media_art_frame.pack_start (media_art_fallback, true, true, 0);

            var media_txt = new Gtk.Box (Gtk.Orientation.VERTICAL, 1);
            media_txt.hexpand = true;
            media_txt.valign = Gtk.Align.CENTER;
            media_title_lbl = new Gtk.Label ("");
            media_title_lbl.xalign = 0.0f;
            media_title_lbl.ellipsize = Pango.EllipsizeMode.END;
            media_title_lbl.max_width_chars = 15;
            add_cls (media_title_lbl, "pcc-title");
            media_artist_lbl = new Gtk.Label ("");
            media_artist_lbl.xalign = 0.0f;
            media_artist_lbl.ellipsize = Pango.EllipsizeMode.END;
            media_artist_lbl.max_width_chars = 16;
            media_artist_lbl.no_show_all = true;
            add_cls (media_artist_lbl, "pcc-sub");
            media_txt.pack_start (media_title_lbl, false, false, 0);
            media_txt.pack_start (media_artist_lbl, false, false, 0);

            var media_ctrls = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 3);
            media_ctrls.valign = Gtk.Align.CENTER;
            var prev_btn = make_flat_icon_btn ("media-skip-backward-symbolic", "上一曲");
            prev_btn.clicked.connect (() => sys.mpris_command ("Previous"));

            media_play_icon = new Gtk.Image.from_icon_name ("media-playback-start-symbolic", Gtk.IconSize.MENU);
            media_play_icon.pixel_size = 14;
            var play_btn = new Gtk.Button ();
            play_btn.tooltip_text = "播放 / 暂停";
            play_btn.valign = Gtk.Align.CENTER;
            play_btn.add (media_play_icon);
            add_cls (play_btn, "pcc-media-play-btn");
            play_btn.clicked.connect (() => sys.mpris_command ("PlayPause"));

            var next_btn = make_flat_icon_btn ("media-skip-forward-symbolic", "下一曲");
            next_btn.clicked.connect (() => sys.mpris_command ("Next"));

            media_ctrls.pack_start (prev_btn, false, false, 0);
            media_ctrls.pack_start (play_btn, false, false, 0);
            media_ctrls.pack_start (next_btn, false, false, 0);

            media_box.pack_start (media_art_frame, false, false, 0);
            media_box.pack_start (media_txt, true, true, 0);
            media_box.pack_end (media_ctrls, false, false, 0);
            media_art_frame.show ();
            media_txt.show_all ();
            media_ctrls.show_all ();
            page.pack_start (media_box, false, false, 0);

            // 4. Engraved Separator + Native libquick-settings Circular Footer Bar
            page.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 0);

            var footer_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            footer_row.margin_top = 2;

            var left_tools = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var snip_btn = make_circular_btn ("applets-screenshooter-symbolic", "截屏");
            snip_btn.clicked.connect (() => {
                close ();
                Timeout.add (110, () => {
                    sys.trigger_screenshot ();
                    return Source.REMOVE;
                });
            });
            var clip_btn = make_circular_btn ("edit-paste-symbolic", "剪贴板历史");
            clip_btn.clicked.connect (() => {
                close ();
                sys.trigger_clipboard ();
            });
            var ov_btn = make_circular_btn ("view-grid-symbolic", "多任务视图");
            ov_btn.clicked.connect (() => {
                close ();
                sys.trigger_overview ();
            });
            left_tools.pack_start (snip_btn, false, false, 0);
            left_tools.pack_start (clip_btn, false, false, 0);
            left_tools.pack_start (ov_btn, false, false, 0);

            var right_session = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var cfg_btn = make_circular_btn ("preferences-system-symbolic", "系统设置");
            cfg_btn.clicked.connect (() => {
                close ();
                sys.open_settings ();
            });
            var lock_btn = make_circular_btn ("system-lock-screen-symbolic", "锁定屏幕");
            lock_btn.clicked.connect (() => {
                close ();
                sys.lock_screen ();
            });
            var power_btn = make_circular_btn ("system-shutdown-symbolic", "电源与会话");
            power_btn.clicked.connect (() => navigate_to ("power"));
            right_session.pack_start (cfg_btn, false, false, 0);
            right_session.pack_start (lock_btn, false, false, 0);
            right_session.pack_start (power_btn, false, false, 0);

            footer_row.pack_start (left_tools, false, false, 0);
            footer_row.pack_end (right_session, false, false, 0);
            page.pack_start (footer_row, false, false, 0);

            return page;
        }

        // ---- Subpage 1: Network ----

        private Gtk.Widget build_network_page () {
            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);

            var hdr = make_subpage_header ("网络");
            net_refresh_icon = new DynamicRefreshIcon (15);
            net_scan_btn = new Gtk.Button ();
            net_scan_btn.tooltip_text = "扫描 Wi-Fi 网络";
            net_scan_btn.no_show_all = true;
            net_scan_btn.add (net_refresh_icon);
            net_refresh_icon.show ();
            add_cls (net_scan_btn, "flat");
            add_cls (net_scan_btn, "pcc-icon-btn");
            net_scan_btn.clicked.connect (() => {
                net_error_lbl.visible = false;
                net.request_wifi_scan ();
            });

            net_sub_wifi_sw = new Gtk.Switch ();
            net_sub_wifi_sw.valign = Gtk.Align.CENTER;
            net_sub_wifi_sw.no_show_all = true;
            net_sub_wifi_sw.notify["active"].connect (() => {
                if (!syncing_ui) {
                    net_error_lbl.visible = false;
                    net.apply_wifi_enabled (net_sub_wifi_sw.active);
                }
            });

            hdr.pack_end (net_sub_wifi_sw, false, false, 0);
            hdr.pack_end (net_scan_btn, false, false, 0);
            page.pack_start (hdr, false, false, 0);
            page.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 0);

            net_error_lbl = new Gtk.Label ("");
            net_error_lbl.xalign = 0.0f;
            net_error_lbl.wrap = true;
            net_error_lbl.no_show_all = true;
            net_error_lbl.visible = false;
            add_cls (net_error_lbl, "pcc-error-lbl");
            page.pack_start (net_error_lbl, false, false, 0);

            // Wired Ethernet row
            net_eth_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            net_eth_row.no_show_all = true;
            net_eth_row.visible = false;
            net_eth_row.margin_start = 4;
            net_eth_row.margin_end = 2;
            net_eth_row.margin_top = 2;
            net_eth_row.margin_bottom = 2;

            net_eth_emblem = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            net_eth_emblem.set_size_request (34, 34);
            net_eth_emblem.halign = Gtk.Align.START;
            net_eth_emblem.valign = Gtk.Align.CENTER;
            add_cls (net_eth_emblem, "pcc-net-emblem");
            var eth_ico = new DynamicNetworkIcon (17);
            eth_ico.set_state (NetworkPrimaryType.ETHERNET, 100);
            net_eth_emblem.pack_start (eth_ico, true, true, 0);

            var eth_txt = new Gtk.Box (Gtk.Orientation.VERTICAL, 1);
            eth_txt.hexpand = true;
            eth_txt.valign = Gtk.Align.CENTER;
            net_eth_title = new Gtk.Label ("有线网络");
            net_eth_title.xalign = 0.0f;
            net_eth_title.ellipsize = Pango.EllipsizeMode.END;
            net_eth_title.max_width_chars = 16;
            add_cls (net_eth_title, "pcc-title");
            net_eth_sub = new Gtk.Label ("已连接");
            net_eth_sub.xalign = 0.0f;
            net_eth_sub.ellipsize = Pango.EllipsizeMode.END;
            net_eth_sub.max_width_chars = 22;
            add_cls (net_eth_sub, "pcc-sub");
            eth_txt.pack_start (net_eth_title, false, false, 0);
            eth_txt.pack_start (net_eth_sub, false, false, 0);

            net_eth_action_btn = new Gtk.Button.with_label ("断开");
            net_eth_action_btn.valign = Gtk.Align.CENTER;
            add_cls (net_eth_action_btn, "pcc-subtle-btn");
            net_eth_action_btn.clicked.connect (() => {
                net_error_lbl.visible = false;
                net.toggle_ethernet ();
            });

            net_eth_row.pack_start (net_eth_emblem, false, false, 0);
            net_eth_row.pack_start (eth_txt, true, true, 0);
            net_eth_row.pack_end (net_eth_action_btn, false, false, 0);
            net_eth_emblem.show_all ();
            eth_txt.show_all ();
            net_eth_action_btn.show ();
            page.pack_start (net_eth_row, false, false, 0);

            // Wi-Fi list
            var wifi_hdr = new Gtk.Label ("无线网络");
            wifi_hdr.xalign = 0.0f;
            add_cls (wifi_hdr, "pcc-section-lbl");
            page.pack_start (wifi_hdr, false, false, 0);

            net_wifi_list_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1);
            net_wifi_list_box.hexpand = true;
            var wifi_scroll = new Gtk.ScrolledWindow (null, null);
            wifi_scroll.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
            wifi_scroll.propagate_natural_height = true;
            wifi_scroll.max_content_height = 220;
            wifi_scroll.add (net_wifi_list_box);
            page.pack_start (wifi_scroll, true, true, 0);

            page.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 0);
            page.pack_start (make_settings_footer_btn ("网络设置…", "settings://network"), false, false, 0);

            return page;
        }

        // ---- Subpage 2: Sound ----

        private Gtk.Widget build_sound_page () {
            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            page.pack_start (make_subpage_header ("声音"), false, false, 0);
            page.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 0);

            var dev_hdr = new Gtk.Label ("输出设备");
            dev_hdr.xalign = 0.0f;
            add_cls (dev_hdr, "pcc-section-lbl");
            page.pack_start (dev_hdr, false, false, 0);

            sound_devices_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1);
            page.pack_start (sound_devices_box, false, false, 0);

            page.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 0);

            var apps_hdr = new Gtk.Label ("应用音量");
            apps_hdr.xalign = 0.0f;
            add_cls (apps_hdr, "pcc-section-lbl");
            page.pack_start (apps_hdr, false, false, 0);

            sound_apps_empty_lbl = new Gtk.Label ("当前没有应用正在播放音频");
            sound_apps_empty_lbl.xalign = 0.0f;
            sound_apps_empty_lbl.margin_start = 4;
            sound_apps_empty_lbl.margin_top = 2;
            sound_apps_empty_lbl.margin_bottom = 4;
            sound_apps_empty_lbl.no_show_all = true;
            add_cls (sound_apps_empty_lbl, "pcc-sub");
            page.pack_start (sound_apps_empty_lbl, false, false, 0);

            sound_apps_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            sound_apps_box.hexpand = true;
            var apps_scroll = new Gtk.ScrolledWindow (null, null);
            apps_scroll.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
            apps_scroll.propagate_natural_height = true;
            apps_scroll.max_content_height = 200;
            apps_scroll.add (sound_apps_box);
            page.pack_start (apps_scroll, true, true, 0);

            // Input microphone section
            sound_input_section = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            sound_input_section.no_show_all = true;
            sound_input_section.visible = false;
            var mic_sep = new Gtk.Separator (Gtk.Orientation.HORIZONTAL);
            sound_input_section.pack_start (mic_sep, false, false, 0);

            sound_mic_name_lbl = new Gtk.Label ("输入麦克风");
            sound_mic_name_lbl.xalign = 0.0f;
            sound_mic_name_lbl.ellipsize = Pango.EllipsizeMode.END;
            sound_mic_name_lbl.max_width_chars = 30;
            add_cls (sound_mic_name_lbl, "pcc-section-lbl");
            sound_input_section.pack_start (sound_mic_name_lbl, false, false, 0);

            var mic_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            sound_mic_icon = new Gtk.Image.from_icon_name ("audio-input-microphone-symbolic", Gtk.IconSize.MENU);
            sound_mic_icon.pixel_size = 16;
            sound_mic_mute_btn = new Gtk.Button ();
            sound_mic_mute_btn.tooltip_text = "静音/取消静音麦克风";
            sound_mic_mute_btn.add (sound_mic_icon);
            add_cls (sound_mic_mute_btn, "flat");
            add_cls (sound_mic_mute_btn, "pcc-icon-btn");
            sound_mic_mute_btn.clicked.connect (() => audio.toggle_input_mute ());

            sound_mic_scale = new Gtk.Scale.with_range (Gtk.Orientation.HORIZONTAL, 0.0, 1.0, 0.02);
            sound_mic_scale.draw_value = false;
            sound_mic_scale.hexpand = true;
            sound_mic_scale.valign = Gtk.Align.CENTER;
            add_cls (sound_mic_scale, "pcc-native-scale");
            sound_mic_scale.value_changed.connect (() => {
                if (!syncing_ui) {
                    audio.set_input_volume_fraction (sound_mic_scale.get_value ());
                }
            });

            sound_mic_pct = new Gtk.Label ("100%");
            sound_mic_pct.width_chars = 4;
            sound_mic_pct.xalign = 1.0f;
            sound_mic_pct.valign = Gtk.Align.CENTER;
            add_cls (sound_mic_pct, "pcc-percent");

            mic_row.pack_start (sound_mic_mute_btn, false, false, 0);
            mic_row.pack_start (sound_mic_scale, true, true, 0);
            mic_row.pack_end (sound_mic_pct, false, false, 0);
            sound_input_section.pack_start (mic_row, false, false, 0);
            mic_sep.show ();
            sound_mic_name_lbl.show ();
            mic_row.show_all ();
            page.pack_start (sound_input_section, false, false, 0);

            page.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 0);
            page.pack_start (make_settings_footer_btn ("声音设置…", "settings://sound"), false, false, 0);

            return page;
        }

        // ---- Subpage 3: Caffeine ----

        private Gtk.Widget build_caffeine_page () {
            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 5);

            var hdr = make_subpage_header ("咖啡因防熄屏");
            caff_sub_sw = new Gtk.Switch ();
            caff_sub_sw.valign = Gtk.Align.CENTER;
            caff_sub_sw.notify["active"].connect (() => {
                if (!syncing_ui) {
                    sys.set_caffeine (caff_sub_sw.active);
                }
            });
            hdr.pack_end (caff_sub_sw, false, false, 0);
            page.pack_start (hdr, false, false, 0);
            page.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 0);

            caff_sub_status_lbl = new Gtk.Label ("当前已关闭");
            caff_sub_status_lbl.xalign = 0.0f;
            caff_sub_status_lbl.margin_start = 4;
            caff_sub_status_lbl.ellipsize = Pango.EllipsizeMode.END;
            caff_sub_status_lbl.max_width_chars = 32;
            add_cls (caff_sub_status_lbl, "pcc-sub");
            page.pack_start (caff_sub_status_lbl, false, false, 0);

            var dur_hdr = new Gtk.Label ("持续时长");
            dur_hdr.xalign = 0.0f;
            add_cls (dur_hdr, "pcc-section-lbl");
            page.pack_start (dur_hdr, false, false, 0);

            int[] durs = { 15, 30, 60, 120, 240, 0 };
            string[] dur_labels = { "15 分钟", "30 分钟", "1 小时", "2 小时", "4 小时", "永久（直到手动关闭）" };
            var dur_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1);
            for (int i = 0; i < durs.length; i++) {
                int mins = durs[i];
                Gtk.Image check_img;
                var row_btn = make_radio_row (dur_labels[i], out check_img);
                row_btn.clicked.connect (() => sys.apply_caffeine_duration (mins));
                caff_dur_checks[mins] = check_img;
                dur_box.pack_start (row_btn, false, false, 0);
            }
            page.pack_start (dur_box, false, false, 0);

            page.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 0);

            var mode_hdr = new Gtk.Label ("抑制模式");
            mode_hdr.xalign = 0.0f;
            add_cls (mode_hdr, "pcc-section-lbl");
            page.pack_start (mode_hdr, false, false, 0);

            string[] mode_keys = { "idle-sleep", "sleep-only" };
            string[] mode_labels = { "防止熄屏与休眠", "仅防止自动休眠" };
            var mode_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1);
            for (int i = 0; i < mode_keys.length; i++) {
                string mkey = mode_keys[i];
                Gtk.Image check_img;
                var row_btn = make_radio_row (mode_labels[i], out check_img);
                row_btn.clicked.connect (() => sys.apply_caffeine_mode (mkey));
                caff_mode_checks[mkey] = check_img;
                mode_box.pack_start (row_btn, false, false, 0);
            }
            page.pack_start (mode_box, false, false, 0);

            return page;
        }

        // ---- Subpage 4: Power & Session ----

        private Gtk.Widget build_power_page () {
            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            page.pack_start (make_subpage_header ("电源与会话"), false, false, 0);
            page.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 0);

            var lock_row = make_action_row ("system-lock-screen-symbolic", "锁定屏幕", false);
            lock_row.clicked.connect (() => {
                close ();
                sys.lock_screen ();
            });

            var susp_row = make_action_row ("weather-clear-night-symbolic", "挂起", false);
            susp_row.clicked.connect (() => {
                close ();
                sys.suspend_system ();
            });

            var logout_row = make_action_row ("system-log-out-symbolic", "注销…", false);
            logout_row.clicked.connect (() => {
                close ();
                sys.logout_session ();
            });

            var reboot_row = make_action_row ("system-reboot-symbolic", "重新启动…", false);
            reboot_row.clicked.connect (() => {
                close ();
                sys.reboot_system ();
            });

            var shut_row = make_action_row ("system-shutdown-symbolic", "关机…", true);
            shut_row.clicked.connect (() => {
                close ();
                sys.shutdown_system ();
            });

            page.pack_start (lock_row, false, false, 0);
            page.pack_start (susp_row, false, false, 0);
            page.pack_start (new Gtk.Separator (Gtk.Orientation.HORIZONTAL), false, false, 0);
            page.pack_start (logout_row, false, false, 0);
            page.pack_start (reboot_row, false, false, 0);
            page.pack_start (shut_row, false, false, 0);

            return page;
        }

        // =====================================================================
        // Widget Helper Factories
        // =====================================================================

        private void navigate_to (string page_name) {
            if (stack == null) {
                return;
            }
            if (page_name == "network") {
                net_error_lbl.visible = false;
                if (net.has_wifi && net.wifi_enabled) {
                    net.request_wifi_scan ();
                }
            } else if (page_name == "caffeine") {
                sys.refresh_caffeine_async.begin ();
            }
            stack.set_visible_child_name (page_name);
        }

        private Gtk.Box make_subpage_header (string title) {
            var hdr = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            var back_btn = new Gtk.Button ();
            back_btn.tooltip_text = "返回主页";
            add_cls (back_btn, "flat");
            add_cls (back_btn, "pcc-icon-btn");
            back_btn.add (new Gtk.Image.from_icon_name ("go-previous-symbolic", Gtk.IconSize.MENU));
            back_btn.clicked.connect (() => {
                expanded_pw_ssid = "";
                if (stack != null) {
                    stack.set_visible_child_name ("main");
                }
            });

            var title_lbl = new Gtk.Label (title);
            title_lbl.xalign = 0.0f;
            title_lbl.hexpand = true;
            add_cls (title_lbl, "pcc-page-title");

            hdr.pack_start (back_btn, false, false, 0);
            hdr.pack_start (title_lbl, true, true, 0);
            return hdr;
        }

        private Gtk.Box make_square_tile_col (Gtk.Widget icon, string label, string tooltip, out Gtk.Button btn_out) {
            var col = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            col.halign = Gtk.Align.CENTER;
            btn_out = new Gtk.Button ();
            btn_out.halign = Gtk.Align.CENTER;
            btn_out.tooltip_text = tooltip;
            btn_out.add (icon);
            add_cls (btn_out, "pcc-sq-tile");

            var lbl = new Gtk.Label (label);
            lbl.halign = Gtk.Align.CENTER;
            add_cls (lbl, "pcc-tile-lbl");

            col.pack_start (btn_out, false, false, 0);
            col.pack_start (lbl, false, false, 0);
            return col;
        }

        private Gtk.Button make_circular_btn (string icon_name, string tooltip) {
            var btn = new Gtk.Button ();
            var img = new Gtk.Image.from_icon_name (icon_name, Gtk.IconSize.MENU);
            img.pixel_size = 16;
            btn.add (img);
            btn.tooltip_text = tooltip;
            btn.valign = Gtk.Align.CENTER;
            add_cls (btn, "pcc-circ-btn");
            return btn;
        }

        private Gtk.Button make_chevron_btn (string tooltip) {
            var btn = new Gtk.Button ();
            btn.add (new Gtk.Image.from_icon_name ("go-next-symbolic", Gtk.IconSize.MENU));
            btn.tooltip_text = tooltip;
            btn.valign = Gtk.Align.CENTER;
            add_cls (btn, "flat");
            add_cls (btn, "pcc-icon-btn");
            return btn;
        }

        private Gtk.Button make_flat_icon_btn (string icon_name, string tooltip) {
            var btn = new Gtk.Button ();
            btn.add (new Gtk.Image.from_icon_name (icon_name, Gtk.IconSize.MENU));
            btn.tooltip_text = tooltip;
            btn.valign = Gtk.Align.CENTER;
            add_cls (btn, "flat");
            add_cls (btn, "pcc-icon-btn");
            return btn;
        }

        private Gtk.Button make_radio_row (string label, out Gtk.Image check_out) {
            var btn = new Gtk.Button ();
            btn.hexpand = true;
            add_cls (btn, "flat");
            add_cls (btn, "pcc-row-btn");

            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var lbl = new Gtk.Label (label);
            lbl.xalign = 0.0f;
            lbl.hexpand = true;
            check_out = new Gtk.Image.from_icon_name ("object-select-symbolic", Gtk.IconSize.MENU);
            check_out.pixel_size = 14;
            check_out.no_show_all = true;
            check_out.visible = false;
            add_cls (check_out, "pcc-check-icon");

            row.pack_start (lbl, true, true, 0);
            row.pack_end (check_out, false, false, 0);
            btn.add (row);
            return btn;
        }

        private Gtk.Button make_action_row (string icon_name, string label, bool destructive) {
            var btn = new Gtk.Button ();
            btn.hexpand = true;
            add_cls (btn, "flat");
            add_cls (btn, "pcc-row-btn");
            if (destructive) {
                add_cls (btn, "pcc-destructive");
            }
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            var ico = new Gtk.Image.from_icon_name (icon_name, Gtk.IconSize.MENU);
            ico.pixel_size = 16;
            var lbl = new Gtk.Label (label);
            lbl.xalign = 0.0f;
            lbl.hexpand = true;
            add_cls (lbl, "pcc-title");
            row.pack_start (ico, false, false, 0);
            row.pack_start (lbl, true, true, 0);
            btn.add (row);
            return btn;
        }

        private Gtk.Button make_settings_footer_btn (string label, string uri) {
            var btn = new Gtk.Button ();
            btn.hexpand = true;
            add_cls (btn, "flat");
            add_cls (btn, "pcc-row-btn");
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var ico = new Gtk.Image.from_icon_name ("preferences-system-symbolic", Gtk.IconSize.MENU);
            ico.pixel_size = 14;
            ico.opacity = 0.72;
            var lbl = new Gtk.Label (label);
            lbl.xalign = 0.0f;
            lbl.hexpand = true;
            row.pack_start (ico, false, false, 0);
            row.pack_start (lbl, true, true, 0);
            btn.add (row);
            btn.clicked.connect (() => {
                close ();
                sys.open_settings (uri);
            });
            return btn;
        }

        // =====================================================================
        // Live UI Synchronization
        // =====================================================================

        private void sync_all_ui () {
            sync_panel_icons ();
            if (root_box == null) {
                return;
            }
            sync_theme_class ();
            sync_system_ui ();
            sync_media_ui ();
            sync_caffeine_ui ();
            sync_audio_ui ();
            sync_sound_devices_ui ();
            sync_app_mixer_ui ();
            sync_network_ui ();
            rebuild_wifi_list_ui ();
        }

        private void sync_system_ui () {
            if (root_box == null) {
                return;
            }
            syncing_ui = true;

            set_active_cls (dark_tile, sys.dark_mode);
            dark_tile_icon.set_active (sys.dark_mode);

            set_active_cls (night_tile, sys.night_light);
            night_tile_icon.set_active (sys.night_light);

            set_active_cls (dnd_tile, sys.dnd_enabled);
            dnd_tile_icon.set_active (sys.dnd_enabled);

            syncing_ui = false;
        }

        private void sync_caffeine_ui () {
            if (root_box == null) {
                return;
            }
            syncing_ui = true;

            set_active_cls (caff_tile, sys.caffeine_active);
            caff_tile_icon.set_active (sys.caffeine_active);
            caff_tile_icon.set_animation_allowed (popover_open);
            caff_tile_lbl.label = sys.caffeine_active ? sys.get_caffeine_short_status () : "咖啡因";

            if (caff_sub_sw.active != sys.caffeine_active) {
                caff_sub_sw.active = sys.caffeine_active;
            }

            if (sys.caffeine_active) {
                string mode_str = (sys.caffeine_mode == "sleep-only") ? "仅防止自动休眠" : "防止熄屏与休眠";
                caff_sub_status_lbl.label = "%s · %s".printf (mode_str, sys.get_caffeine_short_status ());
            } else {
                caff_sub_status_lbl.label = "当前已关闭，选择默认时长后开启即可生效";
            }

            foreach (var entry in caff_dur_checks.entries) {
                entry.value.visible = (entry.key == sys.caffeine_duration_minutes);
            }
            foreach (var entry in caff_mode_checks.entries) {
                entry.value.visible = (entry.key == sys.caffeine_mode);
            }

            syncing_ui = false;
        }

        private void sync_media_ui () {
            if (root_box == null) {
                return;
            }
            media_box.visible = sys.media.active;
            if (!sys.media.active) {
                return;
            }
            media_title_lbl.label = sys.media.title.length > 0 ? sys.media.title : "正在播放";
            media_artist_lbl.label = sys.media.artist;
            media_artist_lbl.visible = sys.media.artist.length > 0;
            media_play_icon.set_from_icon_name (
                sys.media.playing ? "media-playback-pause-symbolic" : "media-playback-start-symbolic",
                Gtk.IconSize.MENU
            );

            if (sys.media.art_url != last_art_url) {
                last_art_url = sys.media.art_url;
                bool loaded_art = false;
                if (last_art_url.has_prefix ("file://")) {
                    try {
                        string? local_p = Filename.from_uri (last_art_url);
                        if (local_p != null && FileUtils.test (local_p, FileTest.IS_REGULAR)) {
                            if (media_art_pic.load_file (local_p)) {
                                media_art_pic.visible = true;
                                media_art_fallback.visible = false;
                                loaded_art = true;
                            }
                        }
                    } catch (Error e) {
                        loaded_art = false;
                    }
                }
                if (!loaded_art) {
                    media_art_pic.visible = false;
                    media_art_fallback.visible = true;
                    if (sys.media_app_icon != null) {
                        media_art_fallback.set_from_gicon (sys.media_app_icon, Gtk.IconSize.LARGE_TOOLBAR);
                    } else {
                        media_art_fallback.set_from_icon_name ("audio-x-generic-symbolic", Gtk.IconSize.LARGE_TOOLBAR);
                    }
                }
            }
        }

        private void sync_audio_ui () {
            sync_panel_icons ();
            if (root_box == null) {
                return;
            }
            syncing_ui = true;

            double upper = audio.get_effective_max_volume ();
            if ((upper - last_vol_upper).abs () > 0.005) {
                last_vol_upper = upper;
                main_vol_adj.upper = upper;
                main_vol_scale.clear_marks ();
                if (upper > 1.005) {
                    main_vol_scale.add_mark (1.0, Gtk.PositionType.BOTTOM, null);
                }
            }

            main_vol_icon.set_state (audio.volume, audio.muted);
            set_active_cls (main_mute_btn, !audio.muted && audio.volume > 0.005);

            double shown_vol = audio.muted ? 0.0 : audio.volume.clamp (0.0, upper);
            if ((main_vol_adj.value - shown_vol).abs () > 0.008) {
                main_vol_adj.value = shown_vol;
            }
            int pct = (int) Math.round (audio.volume * 100.0);
            main_vol_pct.label = audio.muted ? "静音" : "%d%%".printf (pct);
            main_vol_pct.opacity = audio.muted ? 0.45 : 0.72;

            audio_summary_dev_lbl.label = audio.default_sink_label;

            sound_input_section.visible = audio.has_input;
            if (audio.has_input) {
                sound_mic_name_lbl.label = "输入 · %s".printf (audio.default_source_label);
                sound_mic_icon.set_from_icon_name (
                    audio.input_muted ? "microphone-sensitivity-muted-symbolic" : "audio-input-microphone-symbolic",
                    Gtk.IconSize.MENU
                );
                if (audio.input_muted) {
                    add_cls (sound_mic_mute_btn, "muted");
                } else {
                    rem_cls (sound_mic_mute_btn, "muted");
                }
                sound_mic_scale.sensitive = !audio.input_muted;
                if ((sound_mic_scale.get_value () - audio.input_volume).abs () > 0.01) {
                    sound_mic_scale.set_value (audio.input_volume);
                }
                sound_mic_pct.label = "%d%%".printf ((int) Math.round (audio.input_volume * 100.0));
                sound_mic_pct.opacity = audio.input_muted ? 0.45 : 0.72;
            }

            syncing_ui = false;
        }

        private void sync_sound_devices_ui () {
            if (root_box == null) {
                return;
            }
            audio_summary_dev_lbl.label = audio.default_sink_label;
            clear_box (sound_devices_box);

            var devs = audio.get_output_devices ();
            if (devs.size == 0) {
                var empty = new Gtk.Label ("未检测到输出设备");
                empty.xalign = 0.0f;
                empty.margin_start = 4;
                add_cls (empty, "pcc-sub");
                sound_devices_box.pack_start (empty, false, false, 0);
                sound_devices_box.show_all ();
                return;
            }

            foreach (var dev in devs) {
                string sink_name = dev.name;
                var btn = new Gtk.Button ();
                btn.hexpand = true;
                add_cls (btn, "flat");
                add_cls (btn, "pcc-row-btn");

                var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var ico = new Gtk.Image.from_icon_name (dev.icon_name, Gtk.IconSize.MENU);
                ico.pixel_size = 15;
                var lbl = new Gtk.Label (dev.display_name);
                lbl.xalign = 0.0f;
                lbl.hexpand = true;
                lbl.ellipsize = Pango.EllipsizeMode.END;
                lbl.max_width_chars = 22;
                if (dev.is_default) {
                    add_cls (lbl, "pcc-title");
                }
                row.pack_start (ico, false, false, 0);
                row.pack_start (lbl, true, true, 0);

                if (dev.is_default) {
                    var chk = new Gtk.Image.from_icon_name ("object-select-symbolic", Gtk.IconSize.MENU);
                    chk.pixel_size = 14;
                    add_cls (chk, "pcc-check-icon");
                    row.pack_end (chk, false, false, 0);
                }
                btn.add (row);
                btn.clicked.connect (() => audio.set_default_sink (sink_name));
                sound_devices_box.pack_start (btn, false, false, 0);
            }
            sound_devices_box.show_all ();
        }

        private void sync_app_mixer_ui () {
            if (root_box == null) {
                return;
            }
            var streams = audio.get_app_streams ();
            int count = streams.size;
            audio_summary_badge.visible = (count > 0);
            if (count > 0) {
                audio_summary_badge.label = "%d 个应用".printf (count);
            }

            sound_apps_empty_lbl.visible = (count == 0);

            var alive = new Gee.HashSet<uint32> ();
            foreach (var s in streams) {
                alive.add (s.index);
                if (app_mixer_rows.has_key (s.index)) {
                    app_mixer_rows[s.index].update_from_stream (s);
                } else {
                    var row = new AppMixerRow (s, audio);
                    app_mixer_rows[s.index] = row;
                    sound_apps_box.pack_start (row, false, false, 0);
                }
            }

            var to_remove = new Gee.ArrayList<uint32> ();
            foreach (var idx in app_mixer_rows.keys) {
                if (!alive.contains (idx)) {
                    to_remove.add (idx);
                }
            }
            foreach (uint32 idx in to_remove) {
                AppMixerRow? row = null;
                if (app_mixer_rows.unset (idx, out row) && row != null) {
                    if (row.get_parent () == sound_apps_box) {
                        sound_apps_box.remove (row);
                    }
                }
            }
        }

        private void sync_network_ui () {
            sync_panel_icons ();
            if (root_box == null) {
                return;
            }
            syncing_ui = true;

            bool net_connected = (net.primary_type == NetworkPrimaryType.ETHERNET ||
                                  net.primary_type == NetworkPrimaryType.WIFI ||
                                  net.primary_type == NetworkPrimaryType.CONNECTING);
            set_active_cls (main_net_emblem, net_connected);
            main_net_icon.set_state (net.primary_type, net.wifi_strength);
            main_net_title.label = net.primary_title;
            main_net_sub.label = net.primary_subtitle;

            main_wifi_sw.visible = net.has_wifi;
            if (net.has_wifi && main_wifi_sw.active != net.wifi_enabled) {
                main_wifi_sw.active = net.wifi_enabled;
            }
            main_net_status_lbl.visible = !net.has_wifi;
            if (!net.has_wifi) {
                main_net_status_lbl.label = net.ethernet_connected ? "已连接" : "未连接";
            }

            net_sub_wifi_sw.visible = net.has_wifi;
            if (net.has_wifi && net_sub_wifi_sw.active != net.wifi_enabled) {
                net_sub_wifi_sw.active = net.wifi_enabled;
            }
            net_scan_btn.visible = net.has_wifi && net.wifi_enabled;
            net_refresh_icon.set_spinning (popover_open && net.wifi_scanning);

            net_eth_row.visible = net.has_ethernet;
            if (net.has_ethernet) {
                set_active_cls (net_eth_emblem, net.ethernet_connected || net.ethernet_connecting);
                net_eth_title.label = net.ethernet_name;
                if (net.ethernet_connecting) {
                    net_eth_sub.label = "正在连接… (%s)".printf (net.ethernet_iface);
                    net_eth_action_btn.label = "取消";
                } else if (net.ethernet_connected) {
                    net_eth_sub.label = "已连接 · %s".printf (net.ethernet_iface);
                    net_eth_action_btn.label = "断开";
                } else {
                    net_eth_sub.label = "未连接 · %s".printf (net.ethernet_iface);
                    net_eth_action_btn.label = "连接";
                }
            }

            syncing_ui = false;
        }

        private void rebuild_wifi_list_ui () {
            if (root_box == null || net_wifi_list_box == null) {
                return;
            }
            if (expanded_pw_ssid.length > 0) {
                return;
            }

            clear_box (net_wifi_list_box);

            if (!net.has_wifi) {
                var lbl = new Gtk.Label ("未检测到无线网卡");
                lbl.xalign = 0.0f;
                lbl.margin_start = 4;
                lbl.margin_top = 4;
                lbl.margin_bottom = 4;
                add_cls (lbl, "pcc-sub");
                net_wifi_list_box.pack_start (lbl, false, false, 0);
                net_wifi_list_box.show_all ();
                return;
            }

            if (!net.wifi_enabled) {
                var lbl = new Gtk.Label ("Wi-Fi 已关闭");
                lbl.xalign = 0.0f;
                lbl.margin_start = 4;
                lbl.margin_top = 4;
                lbl.margin_bottom = 4;
                add_cls (lbl, "pcc-sub");
                net_wifi_list_box.pack_start (lbl, false, false, 0);
                net_wifi_list_box.show_all ();
                return;
            }

            var nets = net.get_wifi_networks ();
            if (nets.size == 0) {
                var lbl = new Gtk.Label (net.wifi_scanning ? "正在扫描附近网络…" : "未发现可用的 Wi-Fi 网络");
                lbl.xalign = 0.0f;
                lbl.margin_start = 4;
                lbl.margin_top = 4;
                lbl.margin_bottom = 4;
                add_cls (lbl, "pcc-sub");
                net_wifi_list_box.pack_start (lbl, false, false, 0);
                net_wifi_list_box.show_all ();
                return;
            }

            foreach (var item in nets) {
                var wrapper = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);

                var row_btn = new Gtk.Button ();
                row_btn.hexpand = true;
                add_cls (row_btn, "flat");
                add_cls (row_btn, "pcc-row-btn");

                var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var sig_ico = new DynamicNetworkIcon (15);
                sig_ico.set_wifi_strength_only ((int) item.strength, item.is_active);

                var ssid_lbl = new Gtk.Label (item.ssid);
                ssid_lbl.xalign = 0.0f;
                ssid_lbl.hexpand = true;
                ssid_lbl.ellipsize = Pango.EllipsizeMode.END;
                ssid_lbl.max_width_chars = 22;
                if (item.is_active) {
                    add_cls (ssid_lbl, "pcc-title");
                }

                row.pack_start (sig_ico, false, false, 0);
                row.pack_start (ssid_lbl, true, true, 0);

                if (item.secured) {
                    var lock_ico = new Gtk.Image.from_icon_name ("network-wireless-encrypted-symbolic", Gtk.IconSize.MENU);
                    lock_ico.pixel_size = 12;
                    lock_ico.opacity = 0.62;
                    row.pack_start (lock_ico, false, false, 0);
                }

                if (item.is_connecting) {
                    var st_lbl = new Gtk.Label ("连接中…");
                    add_cls (st_lbl, "pcc-sub");
                    row.pack_end (st_lbl, false, false, 0);
                } else if (item.is_active) {
                    var chk = new Gtk.Image.from_icon_name ("object-select-symbolic", Gtk.IconSize.MENU);
                    chk.pixel_size = 14;
                    add_cls (chk, "pcc-check-icon");
                    row.pack_end (chk, false, false, 0);
                }

                row_btn.add (row);

                var item_ref = item;
                if (item_ref.is_active) {
                    var active_hbox = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
                    active_hbox.pack_start (row_btn, true, true, 0);
                    var disc_btn = new Gtk.Button.with_label ("断开");
                    disc_btn.valign = Gtk.Align.CENTER;
                    add_cls (disc_btn, "pcc-subtle-btn");
                    disc_btn.clicked.connect (() => {
                        net_error_lbl.visible = false;
                        net.disconnect_wifi ();
                    });
                    active_hbox.pack_end (disc_btn, false, false, 0);
                    row_btn.clicked.connect (() => {
                        net_error_lbl.visible = false;
                        net.disconnect_wifi ();
                    });
                    wrapper.pack_start (active_hbox, false, false, 0);
                } else {
                    row_btn.clicked.connect (() => {
                        net_error_lbl.visible = false;
                        if (item_ref.is_saved || !item_ref.secured) {
                            net.connect_wifi (item_ref);
                        } else if (item_ref.is_enterprise) {
                            close ();
                            sys.open_settings ("settings://network");
                        } else {
                            show_inline_password_box (wrapper, item_ref);
                        }
                    });
                    wrapper.pack_start (row_btn, false, false, 0);
                }

                net_wifi_list_box.pack_start (wrapper, false, false, 0);
            }
            net_wifi_list_box.show_all ();
        }

        private void show_inline_password_box (Gtk.Box parent_wrapper, WifiNetwork item) {
            if (expanded_pw_ssid.length > 0) {
                expanded_pw_ssid = "";
                rebuild_wifi_list_ui ();
                return;
            }

            expanded_pw_ssid = item.ssid;

            var pw_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            add_cls (pw_box, "pcc-pw-box");

            var entry = new Gtk.Entry ();
            entry.placeholder_text = "输入 “%s” 的密码".printf (item.ssid);
            entry.visibility = false;
            entry.input_purpose = Gtk.InputPurpose.PASSWORD;
            entry.secondary_icon_name = "view-reveal-symbolic";
            entry.secondary_icon_activatable = true;
            entry.icon_press.connect ((pos, ev) => {
                if (pos == Gtk.EntryIconPosition.SECONDARY) {
                    entry.visibility = !entry.visibility;
                }
            });

            var btn_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            btn_row.halign = Gtk.Align.END;
            var cancel_btn = new Gtk.Button.with_label ("取消");
            add_cls (cancel_btn, "flat");
            var conn_btn = new Gtk.Button.with_label ("连接");
            add_cls (conn_btn, "suggested-action");

            cancel_btn.clicked.connect (() => {
                expanded_pw_ssid = "";
                rebuild_wifi_list_ui ();
            });

            entry.activate.connect (() => {
                string pw = entry.text;
                if (pw.length > 0) {
                    expanded_pw_ssid = "";
                    net.connect_wifi (item, pw);
                    rebuild_wifi_list_ui ();
                }
            });

            conn_btn.clicked.connect (() => {
                string pw = entry.text;
                if (pw.length > 0) {
                    expanded_pw_ssid = "";
                    net.connect_wifi (item, pw);
                    rebuild_wifi_list_ui ();
                }
            });

            btn_row.pack_start (cancel_btn, false, false, 0);
            btn_row.pack_start (conn_btn, false, false, 0);
            pw_box.pack_start (entry, false, false, 0);
            pw_box.pack_start (btn_row, false, false, 0);

            parent_wrapper.pack_start (pw_box, false, false, 0);
            pw_box.show_all ();
            entry.grab_focus ();
        }
    }
}

public Wingpanel.Indicator? get_indicator (Module module, Wingpanel.IndicatorManager.ServerType server_type) {
    if (server_type != Wingpanel.IndicatorManager.ServerType.SESSION) {
        return null;
    }
    return new PantheonControlCenter.ControlCenterIndicator ();
}
