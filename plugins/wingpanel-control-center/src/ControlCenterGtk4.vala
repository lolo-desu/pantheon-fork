/*
 * ControlCenterGtk4.vala — Pantheon 8 native tactile light-skeuomorphic unified
 * Control Center indicator for GTK4 Wingpanel (wingpanel-9 / Wayland).
 *
 * Aesthetic: Faithfully follows elementary OS 8 native libquick-settings & libsound
 * material language — restrained dynamic @accent_color gradients for active
 * states, neutral tactile light-skeuomorphic square & circular buttons with soft vertical
 * gradient, 1px top inset highlight, and subtle drop shadow; native untouched Gtk.Scale;
 * zero nested card borders; strict 316px popover width; smooth Gtk.Stack slide subpages
 * (main, network, sound, caffeine, power); zero-idle-CPU Cairo dynamic vector icons.
 * SPDX-License-Identifier: MIT
 */

namespace PantheonControlCenter {

    private const string CC_CSS_GTK4 = """
.pcc-panel-cluster {
    padding: 0 2px;
}

.pcc-root {
    padding: 12px 14px 12px 14px;
    background-color: transparent;
}

/* -------------------------------------------------------------------------
 * Tactile Pantheon 8 Light-Skeuomorphic Buttons (Square tiles, Sound sq,
 * Network emblem, Bottom circular action domes, Play circular button)
 * Default rules target Light theme; .pcc-dark overrides for Dark theme.
 * ------------------------------------------------------------------------- */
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

/* Dark theme neutral tactile matte buttons (matches native #545454 / #5f5f5f) */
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

button.pcc-sq-tile.pcc-active drawingarea,
button.pcc-vol-sq.pcc-active drawingarea,
.pcc-net-emblem.pcc-active drawingarea {
    filter: drop-shadow(0 1px 1px rgba(0, 0, 0, 0.24));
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

/* Borderless native menu / list rows (matches libsound & Wingpanel menus) */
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

/* Minimal flat icon buttons (chevrons, back, refresh, media prev/next, app mute) */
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

/* Small secondary action button (e.g. Ethernet disconnect/connect) */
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
    font-variant-numeric: tabular-nums;
    font-size: 11.5px;
    opacity: 0.72;
}

/* Neutral monochrome pill (zero neon blue) */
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

/* Keep native elementary Gtk.Scale look untouched — only tidy vertical padding */
scale.pcc-native-scale {
    padding-top: 4px;
    padding-bottom: 4px;
}

/* Borderless media row & rounded cover-fit album art */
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

/* App mixer row */
.pcc-app-row {
    padding: 3px 2px;
}

/* Inline Wi-Fi password area (restrained neutral inset) */
.pcc-pw-box {
    border-radius: 7px;
    background-color: alpha(@text_color, 0.05);
    border: 1px solid alpha(@text_color, 0.12);
    padding: 8px;
    margin-top: 2px;
    margin-bottom: 4px;
}

/* Restrained accent check icon */
.pcc-check-icon {
    color: @accent_color_700;
}

.pcc-dark .pcc-check-icon {
    color: mix(@accent_color_300, white, 0.15);
}

/* Subtle engraved separator */
.pcc-root separator.horizontal {
    margin-top: 2px;
    margin-bottom: 2px;
}
""";

    /**
     * Exact 38x38 cover-cropped album art DrawingArea so large MPRIS thumbnails
     * never inflate popover natural width or height.
     */
    private class CoverArtWidget : Gtk.DrawingArea {
        private Gdk.Pixbuf? pixbuf = null;
        private int art_size;

        public CoverArtWidget (int size = 38) {
            this.art_size = size;
            content_width = size;
            content_height = size;
            hexpand = false;
            vexpand = false;
            halign = Gtk.Align.CENTER;
            valign = Gtk.Align.CENTER;
            set_draw_func (on_draw);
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
                // Center-crop to square, then scale cleanly at 2x for HiDPI sharpness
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

        public void clear () {
            pixbuf = null;
            queue_draw ();
        }

        private void on_draw (Gtk.DrawingArea area, Cairo.Context cr, int width, int height) {
            if (pixbuf == null || width <= 0 || height <= 0) {
                return;
            }
            double sx = (double) width / (double) pixbuf.get_width ();
            double sy = (double) height / (double) pixbuf.get_height ();
            cr.save ();
            cr.scale (sx, sy);
            Gdk.cairo_set_source_pixbuf (cr, pixbuf, 0.0, 0.0);
            cr.paint ();
            cr.restore ();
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

            add_css_class ("pcc-app-row");
            hexpand = true;

            app_icon = new Gtk.Image () {
                pixel_size = 18
            };

            mute_btn = new Gtk.Button () {
                child = app_icon,
                valign = Gtk.Align.CENTER,
                margin_bottom = 2
            };
            mute_btn.add_css_class ("flat");
            mute_btn.add_css_class ("pcc-icon-btn");
            mute_btn.clicked.connect (() => {
                if (updating) return;
                bool next_mute = !is_muted;
                is_muted = next_mute;
                apply_mute_visuals (next_mute);
                audio.set_app_stream_mute (stream_index, next_mute);
            });

            name_lbl = new Gtk.Label (stream.app_name) {
                xalign = 0.0f,
                hexpand = true,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 16
            };
            name_lbl.add_css_class ("pcc-title");

            pct_lbl = new Gtk.Label ("100%") {
                xalign = 1.0f,
                width_chars = 4
            };
            pct_lbl.add_css_class ("pcc-percent");

            var hdr = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
                hexpand = true
            };
            hdr.append (name_lbl);
            hdr.append (pct_lbl);

            adj = new Gtk.Adjustment (stream.volume.clamp (0.0, AudioBackend.ABS_MAX_VOLUME), 0.0, AudioBackend.ABS_MAX_VOLUME, 0.01, 0.05, 0.0);
            scale = new Gtk.Scale (Gtk.Orientation.HORIZONTAL, adj) {
                draw_value = false,
                hexpand = true
            };
            scale.add_css_class ("pcc-native-scale");
            scale.add_mark (1.0, Gtk.PositionType.BOTTOM, null);

            adj.value_changed.connect (() => {
                if (updating) return;
                double v = adj.value.clamp (0.0, AudioBackend.ABS_MAX_VOLUME);
                pct_lbl.label = "%d%%".printf ((int) Math.round (v * 100.0));
                audio.set_app_stream_volume (stream_index, v);
            });

            var right = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                hexpand = true,
                valign = Gtk.Align.CENTER
            };
            right.append (hdr);
            right.append (scale);

            append (mute_btn);
            append (right);

            update_from_stream (stream);
        }

        private void apply_mute_visuals (bool muted) {
            scale.sensitive = !muted;
            pct_lbl.opacity = muted ? 0.42 : 0.72;
            if (muted) {
                app_icon.icon_name = "audio-volume-muted-symbolic";
                mute_btn.add_css_class ("muted");
                mute_btn.tooltip_text = "取消静音";
            } else {
                if (last_gicon != null) {
                    app_icon.gicon = last_gicon;
                } else {
                    app_icon.icon_name = last_icon_name.length > 0 ? last_icon_name : "audio-x-generic-symbolic";
                }
                mute_btn.remove_css_class ("muted");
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

        // Top-bar 3-icon cluster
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
        private Gtk.CenterBox main_net_emblem;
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
        private Gtk.CenterBox net_eth_emblem;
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
            Object (code_name: "control-center");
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
            css_provider.load_from_string (CC_CSS_GTK4);
            var display = Gdk.Display.get_default ();
            if (display != null) {
                Gtk.StyleContext.add_provider_for_display (
                    display,
                    css_provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 5
                );
            }

            var gtk_settings = Gtk.Settings.get_default ();
            if (gtk_settings != null) {
                gtk_settings.notify["gtk-theme-name"].connect (sync_theme_class);
                gtk_settings.notify["gtk-application-prefer-dark-theme"].connect (sync_theme_class);
                if (gtk_settings.get_class ().find_property ("gtk-interface-color-scheme") != null) {
                    gtk_settings.notify["gtk-interface-color-scheme"].connect (sync_theme_class);
                }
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
            // Measure rendered foreground luminance from the active elementary stylesheet:
            // dark stylesheet has light @text_color (luma > 0.5), light stylesheet has dark @text_color.
            var fg = root_box.get_color ();
            double luma = 0.299 * fg.red + 0.587 * fg.green + 0.114 * fg.blue;
            bool is_dark = (luma > 0.5);
            if (is_dark) {
                root_box.add_css_class ("pcc-dark");
            } else {
                root_box.remove_css_class ("pcc-dark");
            }
        }

        // =====================================================================
        // Top-Bar 3-Icon Merged Cluster
        // =====================================================================

        private void build_panel_cluster () {
            panel_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
                valign = Gtk.Align.CENTER
            };
            panel_box.add_css_class ("pcc-panel-cluster");

            panel_net_icon = new DynamicNetworkIcon (18);
            panel_vol_icon = new DynamicVolumeIcon (18);
            panel_cc_icon = new DynamicControlIcon (18);

            panel_box.append (panel_net_icon);
            panel_box.append (panel_vol_icon);
            panel_box.append (panel_cc_icon);

            // Scroll on panel cluster to adjust master volume (±5%)
            var scroll_ctrl = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.VERTICAL);
            scroll_ctrl.scroll.connect ((dx, dy) => {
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
            });
            panel_box.add_controller (scroll_ctrl);

            // Middle-click on panel cluster toggles mute without opening popover
            var mid_click = new Gtk.GestureClick () {
                button = 2
            };
            mid_click.pressed.connect ((n_press, x, y) => {
                mid_click.set_state (Gtk.EventSequenceState.CLAIMED);
                audio.toggle_mute ();
            });
            panel_box.add_controller (mid_click);
        }

        private void sync_panel_icons () {
            panel_net_icon.set_state (net.primary_type, net.wifi_strength);
            panel_vol_icon.set_state (audio.volume, audio.muted);
            panel_cc_icon.set_active_state (sys.night_light || sys.dnd_enabled || sys.caffeine_active);
            int vol_pct = (int) Math.round (audio.volume * 100.0);
            panel_box.tooltip_text = "%s · 音量 %s".printf (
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
            return panel_box;
        }

        public override Gtk.Widget? get_widget () {
            if (root_box != null) {
                return root_box;
            }

            root_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                width_request = 320
            };
            root_box.add_css_class ("pcc-root");
            root_box.map.connect (sync_theme_class);
            root_box.realize.connect (sync_theme_class);

            stack = new Gtk.Stack () {
                hhomogeneous = true,
                vhomogeneous = false,
                interpolate_size = true,
                transition_type = Gtk.StackTransitionType.SLIDE_LEFT_RIGHT,
                transition_duration = 190
            };

            stack.add_named (build_main_page (), "main");
            stack.add_named (build_network_page (), "network");
            stack.add_named (build_sound_page (), "sound");
            stack.add_named (build_caffeine_page (), "caffeine");
            stack.add_named (build_power_page (), "power");

            stack.visible_child_name = "main";
            root_box.append (stack);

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

            // 1. Borderless Native Network Header Row (tactile 34x34 emblem + status + Wi-Fi switch + chevron)
            var net_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);

            var net_left_btn = new Gtk.Button () {
                hexpand = true
            };
            net_left_btn.add_css_class ("flat");
            net_left_btn.add_css_class ("pcc-row-btn");

            var net_left_inner = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);

            main_net_emblem = new Gtk.CenterBox () {
                width_request = 34,
                height_request = 34,
                hexpand = false,
                vexpand = false,
                halign = Gtk.Align.START,
                valign = Gtk.Align.CENTER
            };
            main_net_emblem.add_css_class ("pcc-net-emblem");
            main_net_icon = new DynamicNetworkIcon (17);
            main_net_emblem.center_widget = main_net_icon;

            var net_txt_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1) {
                valign = Gtk.Align.CENTER,
                hexpand = true
            };
            main_net_title = new Gtk.Label ("网络") {
                xalign = 0.0f,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 15
            };
            main_net_title.add_css_class ("pcc-title");
            main_net_sub = new Gtk.Label ("正在初始化…") {
                xalign = 0.0f,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 18
            };
            main_net_sub.add_css_class ("pcc-sub");
            net_txt_box.append (main_net_title);
            net_txt_box.append (main_net_sub);

            net_left_inner.append (main_net_emblem);
            net_left_inner.append (net_txt_box);
            net_left_btn.child = net_left_inner;
            net_left_btn.clicked.connect (() => navigate_to ("network"));

            main_wifi_sw = new Gtk.Switch () {
                valign = Gtk.Align.CENTER
            };
            main_wifi_sw.tooltip_text = "开关 Wi-Fi";
            main_wifi_sw.notify["active"].connect (() => {
                if (!syncing_ui) {
                    net.apply_wifi_enabled (main_wifi_sw.active);
                }
            });

            main_net_status_lbl = new Gtk.Label ("") {
                valign = Gtk.Align.CENTER,
                visible = false
            };
            main_net_status_lbl.add_css_class ("pcc-sub");

            var net_chev_btn = make_chevron_btn ("管理网络");
            net_chev_btn.clicked.connect (() => navigate_to ("network"));

            net_row.append (net_left_btn);
            net_row.append (main_wifi_sw);
            net_row.append (main_net_status_lbl);
            net_row.append (net_chev_btn);
            page.append (net_row);

            // 2. Native Pantheon 8 Quick-Toggle Row (48x48 tactile rounded squares + centered label below)
            var toggles_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
                homogeneous = true,
                margin_top = 2,
                margin_bottom = 2
            };

            dark_tile_icon = new DynamicDarkModeIcon (20);
            toggles_row.append (make_square_tile_col (dark_tile_icon, "深色模式", "切换深色与浅色外观", out dark_tile));
            dark_tile.clicked.connect (() => sys.toggle_dark_mode ());

            night_tile_icon = new DynamicNightLightIcon (20);
            toggles_row.append (make_square_tile_col (night_tile_icon, "护眼模式", "开关护眼夜间暖色温", out night_tile));
            night_tile.clicked.connect (() => sys.toggle_night_light ());

            dnd_tile_icon = new DynamicDndIcon (20);
            toggles_row.append (make_square_tile_col (dnd_tile_icon, "勿扰专注", "暂停桌面通知提醒", out dnd_tile));
            dnd_tile.clicked.connect (() => sys.toggle_dnd ());

            // Caffeine column: 48x48 tactile square toggles ON/OFF; centered caption opens Caffeine subpage
            var caff_col = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
                halign = Gtk.Align.CENTER
            };
            caff_tile_icon = new DynamicCaffeineIcon (20);
            caff_tile = new Gtk.Button () {
                child = caff_tile_icon,
                halign = Gtk.Align.CENTER,
                tooltip_text = "开启/关闭咖啡因防熄屏"
            };
            caff_tile.add_css_class ("pcc-sq-tile");
            caff_tile.clicked.connect (() => sys.toggle_caffeine ());

            var caff_sub_btn = new Gtk.Button () {
                halign = Gtk.Align.CENTER,
                tooltip_text = "咖啡因时长与模式"
            };
            caff_sub_btn.add_css_class ("flat");
            caff_sub_btn.add_css_class ("pcc-tile-sublink");
            var caff_lbl_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 2) {
                halign = Gtk.Align.CENTER
            };
            caff_tile_lbl = new Gtk.Label ("咖啡因") {
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 7
            };
            caff_tile_lbl.add_css_class ("pcc-tile-lbl");
            var caff_mini_chev = new Gtk.Image.from_icon_name ("go-next-symbolic") {
                pixel_size = 11
            };
            caff_mini_chev.opacity = 0.65;
            caff_lbl_row.append (caff_tile_lbl);
            caff_lbl_row.append (caff_mini_chev);
            caff_sub_btn.child = caff_lbl_row;
            caff_sub_btn.clicked.connect (() => navigate_to ("caffeine"));

            caff_col.append (caff_tile);
            caff_col.append (caff_sub_btn);
            toggles_row.append (caff_col);

            page.append (toggles_row);

            // 3. Engraved Separator + Native libsound-inspired Audio Area
            page.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            var audio_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);

            // Master volume row: 38x38 tactile rounded-square mute button + native Gtk.Scale + % + chevron
            var vol_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            main_vol_icon = new DynamicVolumeIcon (18);
            main_mute_btn = new Gtk.Button () {
                child = main_vol_icon,
                valign = Gtk.Align.CENTER,
                tooltip_text = "静音 / 取消静音"
            };
            main_mute_btn.add_css_class ("pcc-vol-sq");
            main_mute_btn.clicked.connect (() => audio.toggle_mute ());

            main_vol_adj = new Gtk.Adjustment (0.5, 0.0, 1.0, 0.01, 0.05, 0.0);
            main_vol_scale = new Gtk.Scale (Gtk.Orientation.HORIZONTAL, main_vol_adj) {
                draw_value = false,
                hexpand = true,
                valign = Gtk.Align.CENTER
            };
            main_vol_scale.add_css_class ("pcc-native-scale");
            main_vol_adj.value_changed.connect (() => {
                if (!syncing_ui) {
                    audio.set_volume_fraction (main_vol_adj.value);
                }
            });

            main_vol_pct = new Gtk.Label ("50%") {
                width_chars = 4,
                xalign = 1.0f,
                valign = Gtk.Align.CENTER
            };
            main_vol_pct.add_css_class ("pcc-percent");

            var sound_chev = make_chevron_btn ("输出设备与应用混音器");
            sound_chev.clicked.connect (() => navigate_to ("sound"));

            vol_row.append (main_mute_btn);
            vol_row.append (main_vol_scale);
            vol_row.append (main_vol_pct);
            vol_row.append (sound_chev);
            audio_box.append (vol_row);

            // Borderless native audio device & mixer entry row
            var sum_btn = new Gtk.Button () {
                hexpand = true
            };
            sum_btn.add_css_class ("flat");
            sum_btn.add_css_class ("pcc-row-btn");
            var sum_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var sum_ico = new Gtk.Image.from_icon_name ("audio-speakers-symbolic") {
                pixel_size = 15
            };
            sum_ico.opacity = 0.72;
            audio_summary_dev_lbl = new Gtk.Label ("默认输出") {
                xalign = 0.0f,
                hexpand = true,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 20
            };
            audio_summary_dev_lbl.add_css_class ("pcc-sub");

            audio_summary_badge = new Gtk.Label ("") {
                valign = Gtk.Align.CENTER,
                visible = false
            };
            audio_summary_badge.add_css_class ("pcc-badge");

            sum_row.append (sum_ico);
            sum_row.append (audio_summary_dev_lbl);
            sum_row.append (audio_summary_badge);
            sum_btn.child = sum_row;
            sum_btn.clicked.connect (() => navigate_to ("sound"));
            audio_box.append (sum_btn);

            page.append (audio_box);

            // Borderless compact MPRIS Media Strip (visible only when active player exists)
            media_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
                visible = false
            };
            media_box.add_css_class ("pcc-media-row");

            media_art_frame = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                width_request = 38,
                height_request = 38,
                hexpand = false,
                vexpand = false,
                halign = Gtk.Align.START,
                valign = Gtk.Align.CENTER,
                overflow = Gtk.Overflow.HIDDEN
            };
            media_art_frame.add_css_class ("pcc-art-frame");

            media_art_pic = new CoverArtWidget (38) {
                visible = false
            };
            media_art_fallback = new Gtk.Image.from_icon_name ("audio-x-generic-symbolic") {
                pixel_size = 20,
                width_request = 38,
                height_request = 38,
                halign = Gtk.Align.CENTER,
                valign = Gtk.Align.CENTER
            };
            media_art_frame.append (media_art_pic);
            media_art_frame.append (media_art_fallback);

            var media_txt = new Gtk.Box (Gtk.Orientation.VERTICAL, 1) {
                hexpand = true,
                valign = Gtk.Align.CENTER
            };
            media_title_lbl = new Gtk.Label ("") {
                xalign = 0.0f,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 15
            };
            media_title_lbl.add_css_class ("pcc-title");
            media_artist_lbl = new Gtk.Label ("") {
                xalign = 0.0f,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 16
            };
            media_artist_lbl.add_css_class ("pcc-sub");
            media_txt.append (media_title_lbl);
            media_txt.append (media_artist_lbl);

            var media_ctrls = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 3) {
                valign = Gtk.Align.CENTER
            };
            var prev_btn = make_flat_icon_btn ("media-skip-backward-symbolic", "上一曲");
            prev_btn.clicked.connect (() => sys.mpris_command ("Previous"));

            media_play_icon = new Gtk.Image.from_icon_name ("media-playback-start-symbolic") {
                pixel_size = 14
            };
            var play_btn = new Gtk.Button () {
                child = media_play_icon,
                tooltip_text = "播放 / 暂停",
                valign = Gtk.Align.CENTER
            };
            play_btn.add_css_class ("pcc-media-play-btn");
            play_btn.clicked.connect (() => sys.mpris_command ("PlayPause"));

            var next_btn = make_flat_icon_btn ("media-skip-forward-symbolic", "下一曲");
            next_btn.clicked.connect (() => sys.mpris_command ("Next"));

            media_ctrls.append (prev_btn);
            media_ctrls.append (play_btn);
            media_ctrls.append (next_btn);

            media_box.append (media_art_frame);
            media_box.append (media_txt);
            media_box.append (media_ctrls);
            page.append (media_box);

            // 4. Engraved Separator + Native libquick-settings Circular Footer Bar
            page.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            var footer_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                margin_top = 2
            };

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
            left_tools.append (snip_btn);
            left_tools.append (clip_btn);
            left_tools.append (ov_btn);

            var spacer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                hexpand = true
            };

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
            right_session.append (cfg_btn);
            right_session.append (lock_btn);
            right_session.append (power_btn);

            footer_row.append (left_tools);
            footer_row.append (spacer);
            footer_row.append (right_session);
            page.append (footer_row);

            return page;
        }

        // ---- Subpage 1: Network (borderless native Pantheon 8 list) ----

        private Gtk.Widget build_network_page () {
            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);

            var hdr = make_subpage_header ("网络");
            net_refresh_icon = new DynamicRefreshIcon (15);
            net_scan_btn = new Gtk.Button () {
                child = net_refresh_icon,
                tooltip_text = "扫描 Wi-Fi 网络"
            };
            net_scan_btn.add_css_class ("flat");
            net_scan_btn.add_css_class ("pcc-icon-btn");
            net_scan_btn.clicked.connect (() => {
                net_error_lbl.visible = false;
                net.request_wifi_scan ();
            });

            net_sub_wifi_sw = new Gtk.Switch () {
                valign = Gtk.Align.CENTER
            };
            net_sub_wifi_sw.notify["active"].connect (() => {
                if (!syncing_ui) {
                    net_error_lbl.visible = false;
                    net.apply_wifi_enabled (net_sub_wifi_sw.active);
                }
            });

            hdr.append (net_scan_btn);
            hdr.append (net_sub_wifi_sw);
            page.append (hdr);
            page.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            net_error_lbl = new Gtk.Label ("") {
                xalign = 0.0f,
                wrap = true,
                visible = false
            };
            net_error_lbl.add_css_class ("pcc-error-lbl");
            page.append (net_error_lbl);

            // Borderless wired Ethernet row with tactile emblem
            net_eth_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10) {
                visible = false,
                margin_start = 4,
                margin_end = 2,
                margin_top = 2,
                margin_bottom = 2
            };
            net_eth_emblem = new Gtk.CenterBox () {
                width_request = 34,
                height_request = 34,
                hexpand = false,
                vexpand = false,
                halign = Gtk.Align.START,
                valign = Gtk.Align.CENTER
            };
            net_eth_emblem.add_css_class ("pcc-net-emblem");
            var eth_ico = new DynamicNetworkIcon (17);
            eth_ico.set_state (NetworkPrimaryType.ETHERNET, 100);
            net_eth_emblem.center_widget = eth_ico;

            var eth_txt = new Gtk.Box (Gtk.Orientation.VERTICAL, 1) {
                hexpand = true,
                valign = Gtk.Align.CENTER
            };
            net_eth_title = new Gtk.Label ("有线网络") {
                xalign = 0.0f,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 16
            };
            net_eth_title.add_css_class ("pcc-title");
            net_eth_sub = new Gtk.Label ("已连接") {
                xalign = 0.0f,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 22
            };
            net_eth_sub.add_css_class ("pcc-sub");
            eth_txt.append (net_eth_title);
            eth_txt.append (net_eth_sub);

            net_eth_action_btn = new Gtk.Button.with_label ("断开") {
                valign = Gtk.Align.CENTER
            };
            net_eth_action_btn.add_css_class ("pcc-subtle-btn");
            net_eth_action_btn.clicked.connect (() => {
                net_error_lbl.visible = false;
                net.toggle_ethernet ();
            });

            net_eth_row.append (net_eth_emblem);
            net_eth_row.append (eth_txt);
            net_eth_row.append (net_eth_action_btn);
            page.append (net_eth_row);

            // Wi-Fi list
            var wifi_hdr = new Gtk.Label ("无线网络") {
                xalign = 0.0f
            };
            wifi_hdr.add_css_class ("pcc-section-lbl");
            page.append (wifi_hdr);

            net_wifi_list_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1) {
                hexpand = true
            };
            var wifi_scroll = new Gtk.ScrolledWindow () {
                child = net_wifi_list_box,
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                vscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
                propagate_natural_height = true,
                max_content_height = 220
            };
            page.append (wifi_scroll);

            page.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
            page.append (make_settings_footer_btn ("网络设置…", "settings://network"));

            return page;
        }

        // ---- Subpage 2: Sound (borderless native libsound style) ----

        private Gtk.Widget build_sound_page () {
            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            page.append (make_subpage_header ("声音"));
            page.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            var dev_hdr = new Gtk.Label ("输出设备") {
                xalign = 0.0f
            };
            dev_hdr.add_css_class ("pcc-section-lbl");
            page.append (dev_hdr);

            sound_devices_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1);
            page.append (sound_devices_box);

            page.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            var apps_hdr = new Gtk.Label ("应用音量") {
                xalign = 0.0f
            };
            apps_hdr.add_css_class ("pcc-section-lbl");
            page.append (apps_hdr);

            sound_apps_empty_lbl = new Gtk.Label ("当前没有应用正在播放音频") {
                xalign = 0.0f,
                margin_start = 4,
                margin_top = 2,
                margin_bottom = 4
            };
            sound_apps_empty_lbl.add_css_class ("pcc-sub");
            page.append (sound_apps_empty_lbl);

            sound_apps_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
                hexpand = true
            };
            var apps_scroll = new Gtk.ScrolledWindow () {
                child = sound_apps_box,
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                vscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
                propagate_natural_height = true,
                max_content_height = 200
            };
            page.append (apps_scroll);

            // Input microphone section
            sound_input_section = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                visible = false
            };
            sound_input_section.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            sound_mic_name_lbl = new Gtk.Label ("输入麦克风") {
                xalign = 0.0f,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 30
            };
            sound_mic_name_lbl.add_css_class ("pcc-section-lbl");
            sound_input_section.append (sound_mic_name_lbl);

            var mic_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            sound_mic_icon = new Gtk.Image.from_icon_name ("audio-input-microphone-symbolic") {
                pixel_size = 16
            };
            sound_mic_mute_btn = new Gtk.Button () {
                child = sound_mic_icon,
                tooltip_text = "静音/取消静音麦克风"
            };
            sound_mic_mute_btn.add_css_class ("flat");
            sound_mic_mute_btn.add_css_class ("pcc-icon-btn");
            sound_mic_mute_btn.clicked.connect (() => audio.toggle_input_mute ());

            sound_mic_scale = new Gtk.Scale.with_range (Gtk.Orientation.HORIZONTAL, 0.0, 1.0, 0.02) {
                draw_value = false,
                hexpand = true,
                valign = Gtk.Align.CENTER
            };
            sound_mic_scale.add_css_class ("pcc-native-scale");
            sound_mic_scale.value_changed.connect (() => {
                if (!syncing_ui) {
                    audio.set_input_volume_fraction (sound_mic_scale.get_value ());
                }
            });

            sound_mic_pct = new Gtk.Label ("100%") {
                width_chars = 4,
                xalign = 1.0f,
                valign = Gtk.Align.CENTER
            };
            sound_mic_pct.add_css_class ("pcc-percent");

            mic_row.append (sound_mic_mute_btn);
            mic_row.append (sound_mic_scale);
            mic_row.append (sound_mic_pct);
            sound_input_section.append (mic_row);
            page.append (sound_input_section);

            page.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
            page.append (make_settings_footer_btn ("声音设置…", "settings://sound"));

            return page;
        }

        // ---- Subpage 3: Caffeine (borderless compact native list) ----

        private Gtk.Widget build_caffeine_page () {
            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 5);

            var hdr = make_subpage_header ("咖啡因防熄屏");
            caff_sub_sw = new Gtk.Switch () {
                valign = Gtk.Align.CENTER
            };
            caff_sub_sw.notify["active"].connect (() => {
                if (!syncing_ui) {
                    sys.set_caffeine (caff_sub_sw.active);
                }
            });
            hdr.append (caff_sub_sw);
            page.append (hdr);
            page.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            caff_sub_status_lbl = new Gtk.Label ("当前已关闭") {
                xalign = 0.0f,
                margin_start = 4,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 32
            };
            caff_sub_status_lbl.add_css_class ("pcc-sub");
            page.append (caff_sub_status_lbl);

            var dur_hdr = new Gtk.Label ("持续时长") {
                xalign = 0.0f
            };
            dur_hdr.add_css_class ("pcc-section-lbl");
            page.append (dur_hdr);

            int[] durs = { 15, 30, 60, 120, 240, 0 };
            string[] dur_labels = { "15 分钟", "30 分钟", "1 小时", "2 小时", "4 小时", "永久（直到手动关闭）" };
            var dur_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1);
            for (int i = 0; i < durs.length; i++) {
                int mins = durs[i];
                Gtk.Image check_img;
                var row_btn = make_radio_row (dur_labels[i], out check_img);
                row_btn.clicked.connect (() => sys.apply_caffeine_duration (mins));
                caff_dur_checks[mins] = check_img;
                dur_box.append (row_btn);
            }
            page.append (dur_box);

            page.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            var mode_hdr = new Gtk.Label ("抑制模式") {
                xalign = 0.0f
            };
            mode_hdr.add_css_class ("pcc-section-lbl");
            page.append (mode_hdr);

            string[] mode_keys = { "idle-sleep", "sleep-only" };
            string[] mode_labels = { "防止熄屏与休眠", "仅防止自动休眠" };
            var mode_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1);
            for (int i = 0; i < mode_keys.length; i++) {
                string mkey = mode_keys[i];
                Gtk.Image check_img;
                var row_btn = make_radio_row (mode_labels[i], out check_img);
                row_btn.clicked.connect (() => sys.apply_caffeine_mode (mkey));
                caff_mode_checks[mkey] = check_img;
                mode_box.append (row_btn);
            }
            page.append (mode_box);

            return page;
        }

        // ---- Subpage 4: Power & Session ----

        private Gtk.Widget build_power_page () {
            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            page.append (make_subpage_header ("电源与会话"));
            page.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            var lock_row = make_action_row ("system-lock-screen-symbolic", "锁定屏幕", false);
            lock_row.clicked.connect (() => {
                close ();
                sys.lock_screen ();
            });

            // Use crisp monochrome elementary symbolic moon icon (elementary lacks system-suspend-symbolic)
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

            page.append (lock_row);
            page.append (susp_row);
            page.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
            page.append (logout_row);
            page.append (reboot_row);
            page.append (shut_row);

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
            var back_btn = new Gtk.Button () {
                tooltip_text = "返回主页"
            };
            back_btn.add_css_class ("flat");
            back_btn.add_css_class ("pcc-icon-btn");
            back_btn.child = new Gtk.Image.from_icon_name ("go-previous-symbolic");
            back_btn.clicked.connect (() => {
                expanded_pw_ssid = "";
                if (stack != null) {
                    stack.set_visible_child_name ("main");
                }
            });

            var title_lbl = new Gtk.Label (title) {
                xalign = 0.0f,
                hexpand = true
            };
            title_lbl.add_css_class ("pcc-page-title");

            hdr.append (back_btn);
            hdr.append (title_lbl);
            return hdr;
        }

        private Gtk.Box make_square_tile_col (Gtk.Widget icon, string label, string tooltip, out Gtk.Button btn_out) {
            var col = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
                halign = Gtk.Align.CENTER
            };
            btn_out = new Gtk.Button () {
                child = icon,
                halign = Gtk.Align.CENTER,
                tooltip_text = tooltip
            };
            btn_out.add_css_class ("pcc-sq-tile");

            var lbl = new Gtk.Label (label) {
                halign = Gtk.Align.CENTER
            };
            lbl.add_css_class ("pcc-tile-lbl");

            col.append (btn_out);
            col.append (lbl);
            return col;
        }

        private Gtk.Button make_circular_btn (string icon_name, string tooltip) {
            var btn = new Gtk.Button () {
                child = new Gtk.Image.from_icon_name (icon_name) { pixel_size = 16 },
                tooltip_text = tooltip,
                valign = Gtk.Align.CENTER
            };
            btn.add_css_class ("pcc-circ-btn");
            return btn;
        }

        private Gtk.Button make_chevron_btn (string tooltip) {
            var btn = new Gtk.Button () {
                child = new Gtk.Image.from_icon_name ("go-next-symbolic"),
                tooltip_text = tooltip,
                valign = Gtk.Align.CENTER
            };
            btn.add_css_class ("flat");
            btn.add_css_class ("pcc-icon-btn");
            return btn;
        }

        private Gtk.Button make_flat_icon_btn (string icon_name, string tooltip) {
            var btn = new Gtk.Button () {
                child = new Gtk.Image.from_icon_name (icon_name),
                tooltip_text = tooltip,
                valign = Gtk.Align.CENTER
            };
            btn.add_css_class ("flat");
            btn.add_css_class ("pcc-icon-btn");
            return btn;
        }

        private Gtk.Button make_radio_row (string label, out Gtk.Image check_out) {
            var btn = new Gtk.Button () {
                hexpand = true
            };
            btn.add_css_class ("flat");
            btn.add_css_class ("pcc-row-btn");

            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var lbl = new Gtk.Label (label) {
                xalign = 0.0f,
                hexpand = true
            };
            check_out = new Gtk.Image.from_icon_name ("object-select-symbolic") {
                pixel_size = 14,
                visible = false
            };
            check_out.add_css_class ("pcc-check-icon");

            row.append (lbl);
            row.append (check_out);
            btn.child = row;
            return btn;
        }

        private Gtk.Button make_action_row (string icon_name, string label, bool destructive) {
            var btn = new Gtk.Button () {
                hexpand = true
            };
            btn.add_css_class ("flat");
            btn.add_css_class ("pcc-row-btn");
            if (destructive) {
                btn.add_css_class ("pcc-destructive");
            }
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            var ico = new Gtk.Image.from_icon_name (icon_name) {
                pixel_size = 16
            };
            var lbl = new Gtk.Label (label) {
                xalign = 0.0f,
                hexpand = true
            };
            lbl.add_css_class ("pcc-title");
            row.append (ico);
            row.append (lbl);
            btn.child = row;
            return btn;
        }

        private Gtk.Button make_settings_footer_btn (string label, string uri) {
            var btn = new Gtk.Button () {
                hexpand = true
            };
            btn.add_css_class ("flat");
            btn.add_css_class ("pcc-row-btn");
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var ico = new Gtk.Image.from_icon_name ("preferences-system-symbolic") {
                pixel_size = 14
            };
            ico.opacity = 0.72;
            var lbl = new Gtk.Label (label) {
                xalign = 0.0f,
                hexpand = true
            };
            row.append (ico);
            row.append (lbl);
            btn.child = row;
            btn.clicked.connect (() => {
                close ();
                sys.open_settings (uri);
            });
            return btn;
        }

        private static void set_active_class (Gtk.Widget w, bool active) {
            if (active) {
                w.add_css_class ("pcc-active");
            } else {
                w.remove_css_class ("pcc-active");
            }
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

            set_active_class (dark_tile, sys.dark_mode);
            dark_tile_icon.set_active (sys.dark_mode);

            set_active_class (night_tile, sys.night_light);
            night_tile_icon.set_active (sys.night_light);

            set_active_class (dnd_tile, sys.dnd_enabled);
            dnd_tile_icon.set_active (sys.dnd_enabled);

            syncing_ui = false;
        }

        private void sync_caffeine_ui () {
            if (root_box == null) {
                return;
            }
            syncing_ui = true;

            set_active_class (caff_tile, sys.caffeine_active);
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
            media_play_icon.icon_name = sys.media.playing
                ? "media-playback-pause-symbolic"
                : "media-playback-start-symbolic";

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
                        media_art_fallback.gicon = sys.media_app_icon;
                    } else {
                        media_art_fallback.icon_name = "audio-x-generic-symbolic";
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
            // Active steel-blue square button when audible (matches native libsound!), matte gray when muted
            set_active_class (main_mute_btn, !audio.muted && audio.volume > 0.005);

            double shown_vol = audio.muted ? 0.0 : audio.volume.clamp (0.0, upper);
            if ((main_vol_adj.value - shown_vol).abs () > 0.008) {
                main_vol_adj.value = shown_vol;
            }
            int pct = (int) Math.round (audio.volume * 100.0);
            main_vol_pct.label = audio.muted ? "静音" : "%d%%".printf (pct);
            main_vol_pct.opacity = audio.muted ? 0.45 : 0.72;

            audio_summary_dev_lbl.label = audio.default_sink_label;

            // Input mic
            sound_input_section.visible = audio.has_input;
            if (audio.has_input) {
                sound_mic_name_lbl.label = "输入 · %s".printf (audio.default_source_label);
                sound_mic_icon.icon_name = audio.input_muted
                    ? "microphone-sensitivity-muted-symbolic"
                    : "audio-input-microphone-symbolic";
                if (audio.input_muted) {
                    sound_mic_mute_btn.add_css_class ("muted");
                } else {
                    sound_mic_mute_btn.remove_css_class ("muted");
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

            Gtk.Widget? child;
            while ((child = sound_devices_box.get_first_child ()) != null) {
                sound_devices_box.remove (child);
            }

            var devs = audio.get_output_devices ();
            if (devs.size == 0) {
                var empty = new Gtk.Label ("未检测到输出设备") {
                    xalign = 0.0f,
                    margin_start = 4
                };
                empty.add_css_class ("pcc-sub");
                sound_devices_box.append (empty);
                return;
            }

            foreach (var dev in devs) {
                string sink_name = dev.name;
                var btn = new Gtk.Button () {
                    hexpand = true
                };
                btn.add_css_class ("flat");
                btn.add_css_class ("pcc-row-btn");

                var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var ico = new Gtk.Image.from_icon_name (dev.icon_name) {
                    pixel_size = 15
                };
                var lbl = new Gtk.Label (dev.display_name) {
                    xalign = 0.0f,
                    hexpand = true,
                    ellipsize = Pango.EllipsizeMode.END,
                    max_width_chars = 22
                };
                if (dev.is_default) {
                    lbl.add_css_class ("pcc-title");
                }
                row.append (ico);
                row.append (lbl);

                if (dev.is_default) {
                    var chk = new Gtk.Image.from_icon_name ("object-select-symbolic") {
                        pixel_size = 14
                    };
                    chk.add_css_class ("pcc-check-icon");
                    row.append (chk);
                }
                btn.child = row;
                btn.clicked.connect (() => audio.set_default_sink (sink_name));
                sound_devices_box.append (btn);
            }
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
                    sound_apps_box.append (row);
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
            set_active_class (main_net_emblem, net_connected);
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

            // Network subpage header controls
            net_sub_wifi_sw.visible = net.has_wifi;
            if (net.has_wifi && net_sub_wifi_sw.active != net.wifi_enabled) {
                net_sub_wifi_sw.active = net.wifi_enabled;
            }
            net_scan_btn.visible = net.has_wifi && net.wifi_enabled;
            net_refresh_icon.set_spinning (popover_open && net.wifi_scanning);

            // Wired ethernet row
            net_eth_row.visible = net.has_ethernet;
            if (net.has_ethernet) {
                set_active_class (net_eth_emblem, net.ethernet_connected || net.ethernet_connecting);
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

            Gtk.Widget? child;
            while ((child = net_wifi_list_box.get_first_child ()) != null) {
                net_wifi_list_box.remove (child);
            }

            if (!net.has_wifi) {
                var lbl = new Gtk.Label ("未检测到无线网卡") {
                    xalign = 0.0f,
                    margin_start = 4,
                    margin_top = 4,
                    margin_bottom = 4
                };
                lbl.add_css_class ("pcc-sub");
                net_wifi_list_box.append (lbl);
                return;
            }

            if (!net.wifi_enabled) {
                var lbl = new Gtk.Label ("Wi-Fi 已关闭") {
                    xalign = 0.0f,
                    margin_start = 4,
                    margin_top = 4,
                    margin_bottom = 4
                };
                lbl.add_css_class ("pcc-sub");
                net_wifi_list_box.append (lbl);
                return;
            }

            var nets = net.get_wifi_networks ();
            if (nets.size == 0) {
                var lbl = new Gtk.Label (net.wifi_scanning ? "正在扫描附近网络…" : "未发现可用的 Wi-Fi 网络") {
                    xalign = 0.0f,
                    margin_start = 4,
                    margin_top = 4,
                    margin_bottom = 4
                };
                lbl.add_css_class ("pcc-sub");
                net_wifi_list_box.append (lbl);
                return;
            }

            foreach (var item in nets) {
                var wrapper = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);

                var row_btn = new Gtk.Button () {
                    hexpand = true
                };
                row_btn.add_css_class ("flat");
                row_btn.add_css_class ("pcc-row-btn");

                var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var sig_ico = new DynamicNetworkIcon (15);
                sig_ico.set_wifi_strength_only ((int) item.strength, item.is_active);

                var ssid_lbl = new Gtk.Label (item.ssid) {
                    xalign = 0.0f,
                    hexpand = true,
                    ellipsize = Pango.EllipsizeMode.END,
                    max_width_chars = 22
                };
                if (item.is_active) {
                    ssid_lbl.add_css_class ("pcc-title");
                }

                row.append (sig_ico);
                row.append (ssid_lbl);

                if (item.secured) {
                    var lock_ico = new Gtk.Image.from_icon_name ("network-wireless-encrypted-symbolic") {
                        pixel_size = 12
                    };
                    lock_ico.opacity = 0.62;
                    row.append (lock_ico);
                }

                if (item.is_connecting) {
                    var st_lbl = new Gtk.Label ("连接中…");
                    st_lbl.add_css_class ("pcc-sub");
                    row.append (st_lbl);
                } else if (item.is_active) {
                    var chk = new Gtk.Image.from_icon_name ("object-select-symbolic") {
                        pixel_size = 14
                    };
                    chk.add_css_class ("pcc-check-icon");
                    row.append (chk);
                }

                row_btn.child = row;

                var item_ref = item;
                if (item_ref.is_active) {
                    var active_hbox = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
                    active_hbox.append (row_btn);
                    var disc_btn = new Gtk.Button.with_label ("断开") {
                        valign = Gtk.Align.CENTER
                    };
                    disc_btn.add_css_class ("pcc-subtle-btn");
                    disc_btn.clicked.connect (() => {
                        net_error_lbl.visible = false;
                        net.disconnect_wifi ();
                    });
                    active_hbox.append (disc_btn);
                    row_btn.clicked.connect (() => {
                        net_error_lbl.visible = false;
                        net.disconnect_wifi ();
                    });
                    wrapper.append (active_hbox);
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
                    wrapper.append (row_btn);
                }

                net_wifi_list_box.append (wrapper);
            }
        }

        private void show_inline_password_box (Gtk.Box parent_wrapper, WifiNetwork item) {
            if (expanded_pw_ssid.length > 0 && expanded_pw_ssid != item.ssid) {
                expanded_pw_ssid = "";
                rebuild_wifi_list_ui ();
                return;
            }
            if (expanded_pw_ssid == item.ssid) {
                expanded_pw_ssid = "";
                rebuild_wifi_list_ui ();
                return;
            }

            expanded_pw_ssid = item.ssid;

            var pw_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            pw_box.add_css_class ("pcc-pw-box");

            var entry = new Gtk.PasswordEntry () {
                placeholder_text = "输入 “%s” 的密码".printf (item.ssid),
                show_peek_icon = true,
                hexpand = true
            };

            var btn_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
                halign = Gtk.Align.END
            };
            var cancel_btn = new Gtk.Button.with_label ("取消");
            cancel_btn.add_css_class ("flat");
            var conn_btn = new Gtk.Button.with_label ("连接");
            conn_btn.add_css_class ("suggested-action");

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

            btn_row.append (cancel_btn);
            btn_row.append (conn_btn);
            pw_box.append (entry);
            pw_box.append (btn_row);

            parent_wrapper.append (pw_box);
            entry.grab_focus ();
        }
    }
}

#if WINGPANEL_9_SERVER_TYPE
public Wingpanel.Indicator? get_indicator (Module module, Wingpanel.ServerType server_type) {
    if (server_type != Wingpanel.ServerType.SESSION) {
        return null;
    }
    return new PantheonControlCenter.ControlCenterIndicator ();
}
#else
public Wingpanel.Indicator? get_indicator (Module module, Wingpanel.IndicatorManager.ServerType server_type) {
    if (server_type != Wingpanel.IndicatorManager.ServerType.SESSION) {
        return null;
    }
    return new PantheonControlCenter.ControlCenterIndicator ();
}
#endif
