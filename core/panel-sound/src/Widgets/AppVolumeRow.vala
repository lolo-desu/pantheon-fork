/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

public class Sound.Widgets.AppVolumeRow : Gtk.Box {
    public AppStream stream { get; construct; }

    private Gtk.ToggleButton mute_button;
    private Gtk.Image icon_image;
    private Gtk.Label name_label;
    private Gtk.Label percent_label;
    private Gtk.Adjustment adjustment;
    private Gtk.Scale scale;

    private bool updating_from_pa = false;
    private ulong updated_handler_id = 0;
    private ulong max_vol_handler_id = 0;
    private double max_volume = 1.0;

    public AppVolumeRow (AppStream stream) {
        Object (
            stream: stream,
            orientation: Gtk.Orientation.HORIZONTAL,
            spacing: 12
        );
    }

    class construct {
        set_css_name ("app-volume-row");
    }

    private static bool is_zh_locale () {
        foreach (unowned string lang in Intl.get_language_names ()) {
            if (lang.has_prefix ("zh")) {
                return true;
            }
            if (lang == "C" || lang == "POSIX" || lang.has_prefix ("en")) {
                return false;
            }
        }
        return false;
    }

    construct {
        hexpand = true;
        margin_top = 4;
        margin_bottom = 4;
        margin_start = 6;
        margin_end = 12;

        icon_image = new Gtk.Image () {
            pixel_size = 16
        };

        mute_button = new Gtk.ToggleButton () {
            child = icon_image,
            valign = Gtk.Align.CENTER,
            active = !stream.muted
        };
        mute_button.add_css_class ("app-mute-btn");
        mute_button.add_css_class ("flat");

        name_label = new Gtk.Label (stream.app_name) {
            ellipsize = Pango.EllipsizeMode.END,
            halign = Gtk.Align.START,
            hexpand = true,
            max_width_chars = 20,
            xalign = 0
        };

        percent_label = new Gtk.Label ("100%") {
            halign = Gtk.Align.END,
            width_chars = 4,
            xalign = 1
        };
        percent_label.add_css_class (Granite.CssClass.DIM);
        percent_label.add_css_class (Granite.CssClass.SMALL);
        percent_label.add_css_class ("app-volume-percent");

        var header_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            hexpand = true
        };
        header_box.append (name_label);
        header_box.append (percent_label);

        max_volume = compute_max_volume ();

        adjustment = new Gtk.Adjustment (
            stream.volume.clamp (0.0, max_volume),
            0.0,
            max_volume,
            0.01,
            0.05,
            0.0
        );

        scale = new Gtk.Scale (Gtk.Orientation.HORIZONTAL, adjustment) {
            draw_value = false,
            hexpand = true,
            width_request = 160
        };
        scale.add_css_class ("app-volume-scale");
        update_scale_marks ();

        var right_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            valign = Gtk.Align.CENTER
        };
        right_box.append (header_box);
        right_box.append (scale);

        append (mute_button);
        append (right_box);

        sync_from_stream ();

        updated_handler_id = stream.updated.connect (sync_from_stream);

        if (Sound.Indicator.settings != null) {
            max_vol_handler_id = Sound.Indicator.settings.changed["max-volume"].connect (() => {
                sync_from_stream ();
            });
        }

        adjustment.value_changed.connect (() => {
            if (updating_from_pa) {
                return;
            }
            double val = adjustment.value.clamp (0.0, max_volume);
            update_percent_label (val, stream.muted);
            PulseAudioManager.get_default ().set_app_stream_volume (stream, val);
        });

        mute_button.toggled.connect (() => {
            if (updating_from_pa) {
                return;
            }
            bool muted = !mute_button.active;
            apply_mute_visuals (muted);
            update_percent_label (adjustment.value, muted);
            PulseAudioManager.get_default ().set_app_stream_mute (stream, muted);
        });
    }

    public override void dispose () {
        if (updated_handler_id != 0 && stream != null) {
            SignalHandler.disconnect (stream, updated_handler_id);
            updated_handler_id = 0;
        }
        if (max_vol_handler_id != 0 && Sound.Indicator.settings != null) {
            SignalHandler.disconnect (Sound.Indicator.settings, max_vol_handler_id);
            max_vol_handler_id = 0;
        }
        base.dispose ();
    }

    private double compute_max_volume () {
        double configured = 1.0;
        if (Sound.Indicator.settings != null) {
            configured = Sound.Indicator.settings.get_double ("max-volume") / 100.0;
        }
        double upper = configured.clamp (1.0, PulseAudioManager.MAX_APP_VOLUME);
        // Never snap an already-boosted (>100%) stream down to 100%
        if (stream.volume > upper) {
            upper = PulseAudioManager.MAX_APP_VOLUME;
        }
        return upper;
    }

    private void update_scale_marks () {
        scale.clear_marks ();
        if (max_volume > 1.005) {
            scale.add_mark (1.0, Gtk.PositionType.BOTTOM, null);
        }
    }

    private void apply_mute_visuals (bool muted) {
        scale.sensitive = !muted;
        if (muted) {
            icon_image.icon_name = "audio-volume-muted-symbolic";
            mute_button.add_css_class ("muted");
            mute_button.tooltip_text = is_zh_locale () ? "取消静音" : _("Unmute");
        } else {
            if (stream.gicon != null) {
                icon_image.gicon = stream.gicon;
            } else {
                icon_image.icon_name = stream.icon_name;
            }
            mute_button.remove_css_class ("muted");
            mute_button.tooltip_text = is_zh_locale () ? "静音" : _("Mute");
        }
    }

    private void update_percent_label (double vol, bool muted) {
        int pct = (int) Math.round (vol.clamp (0.0, PulseAudioManager.MAX_APP_VOLUME) * 100.0);
        percent_label.label = @"$(pct)%";
        percent_label.opacity = muted ? 0.45 : 1.0;
    }

    private void sync_from_stream () {
        updating_from_pa = true;

        double new_max = compute_max_volume ();
        if ((new_max - max_volume).abs () > 0.005) {
            max_volume = new_max;
            adjustment.upper = max_volume;
            update_scale_marks ();
        }

        name_label.label = stream.app_name;

        if (stream.media_name != "" && stream.media_name != stream.app_name) {
            tooltip_text = "%s — %s".printf (stream.app_name, stream.media_name);
        } else {
            tooltip_text = stream.app_name;
        }

        mute_button.active = !stream.muted;
        apply_mute_visuals (stream.muted);

        // Visually dim corked (paused/idle) streams
        opacity = stream.corked ? 0.65 : 1.0;

        double target = stream.volume.clamp (0.0, max_volume);
        if ((adjustment.value - target).abs () > 0.005) {
            adjustment.value = target;
        }
        update_percent_label (target, stream.muted);

        updating_from_pa = false;
    }
}
