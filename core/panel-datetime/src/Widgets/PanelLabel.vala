/*
 * Copyright (c) 2011-2015 elementary LLC. (https://elementary.io)
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public
 * License as published by the Free Software Foundation; either
 * version 2 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * General Public License for more details.
 *
 * You should have received a copy of the GNU General Public
 * License along with this program; if not, write to the
 * Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
 * Boston, MA 02110-1301 USA.
 */

public class DateTime.Widgets.PanelLabel : Gtk.Box {
    private const string[] ZH_WEEKDAYS = {
        "周一", "周二", "周三", "周四", "周五", "周六", "周日"
    };

    private Gtk.Label date_label;
    private Gtk.Label time_label;
    private Services.TimeManager time_manager;

    public string clock_format { get; set; }
    public bool clock_show_seconds { get; set; }
    public bool clock_show_weekday { get; set; }

    construct {
        date_label = new Gtk.Label (null) {
            margin_end = is_chinese_locale () ? 6 : 12
        };

        var date_revealer = new Gtk.Revealer () {
            transition_type = Gtk.RevealerTransitionType.SLIDE_LEFT,
            child = date_label
        };

        time_label = new Gtk.Label (null) {
            use_markup = true
        };

        valign = Gtk.Align.CENTER;
        append (date_revealer);
        append (time_label);

        var clock_settings = new GLib.Settings ("io.elementary.desktop.wingpanel.datetime");
        clock_settings.bind ("clock-format", this, "clock-format", SettingsBindFlags.DEFAULT);
        clock_settings.bind ("clock-show-seconds", this, "clock-show-seconds", SettingsBindFlags.DEFAULT);
        clock_settings.bind ("clock-show-date", date_revealer, "reveal_child", SettingsBindFlags.DEFAULT);
        clock_settings.bind ("clock-show-weekday", this, "clock-show-weekday", SettingsBindFlags.DEFAULT);

        notify.connect (() => {
            update_labels ();
        });

        time_manager = Services.TimeManager.get_default ();
        time_manager.minute_changed.connect (update_labels);
        time_manager.notify["is-12h"].connect (update_labels);
        update_labels ();

        var gesture_click = new Gtk.GestureClick () {
            button = Gdk.BUTTON_MIDDLE
        };
        gesture_click.pressed.connect (on_pressed);
        add_controller (gesture_click);
    }

    public static bool is_chinese_locale () {
        unowned string? lc_time = GLib.Intl.setlocale (GLib.LocaleCategory.TIME, null);
        if (lc_time != null && lc_time.length > 0 && lc_time != "C" && lc_time != "POSIX") {
            return lc_time.has_prefix ("zh");
        }

        var lang_names = GLib.Intl.get_language_names ();
        if (lang_names.length > 0 && lang_names[0].has_prefix ("zh")) {
            return true;
        }

        return false;
    }

    public static string format_zh_date (GLib.DateTime dt, bool show_weekday) {
        int month = dt.get_month ();
        int day = dt.get_day_of_month ();

        if (show_weekday) {
            int dow = dt.get_day_of_week ();
            unowned string weekday = (dow >= 1 && dow <= 7) ? ZH_WEEKDAYS[dow - 1] : "";
            return "%d月%d日, %s".printf (month, day, weekday);
        }

        return "%d月%d日".printf (month, day);
    }

    public static unowned string get_zh_period (int hour) {
        if (hour < 6) {
            return "凌晨";
        } else if (hour < 9) {
            return "早上";
        } else if (hour < 12) {
            return "上午";
        } else if (hour == 12) {
            return "中午";
        } else if (hour < 18) {
            return "下午";
        } else {
            return "晚上";
        }
    }

    public static string format_zh_time (GLib.DateTime dt, bool is_12h, bool show_seconds) {
        int hour = dt.get_hour ();
        int minute = dt.get_minute ();
        int second = dt.get_second ();

        if (is_12h) {
            int hour_12 = (hour == 0) ? 0 : (hour > 12 ? hour - 12 : hour);
            unowned string period = get_zh_period (hour);
            if (show_seconds) {
                return "%d:%02d:%02d %s".printf (hour_12, minute, second, period);
            }
            return "%d:%02d %s".printf (hour_12, minute, period);
        }

        if (show_seconds) {
            return "%02d:%02d:%02d".printf (hour, minute, second);
        }
        return "%02d:%02d".printf (hour, minute);
    }

    private void update_labels () {
        if (is_chinese_locale ()) {
            date_label.margin_end = 6;
            var current_time = time_manager.get_current_time ();
            if (current_time == null) {
                date_label.label = "undef";
                time_label.label = "undef";
                return;
            }

            if (clock_format == "ISO8601") {
                date_label.label = current_time.format ("%F");
            } else {
                date_label.label = format_zh_date (current_time, clock_show_weekday);
            }

            var time_str = format_zh_time (current_time, time_manager.is_12h, clock_show_seconds);
            time_label.label = GLib.Markup.printf_escaped ("<span font_features='tnum'>%s</span>", time_str);
            return;
        }

        date_label.margin_end = 12;

        string date_format;
        if (clock_format == "ISO8601") {
            date_format = "%F";
        } else {
            date_format = Granite.DateTime.get_default_date_format (clock_show_weekday, true, false);
        }

        date_label.label = time_manager.format (date_format);

        string time_format = Granite.DateTime.get_default_time_format (time_manager.is_12h, clock_show_seconds);
        time_label.label = GLib.Markup.printf_escaped ("<span font_features='tnum'>%s</span>", time_manager.format (time_format));
    }

    private void on_pressed () {
        var command = "io.elementary.calendar --show-day %s".printf (new GLib.DateTime.now_local ().format ("%F"));
        try {
            var appinfo = AppInfo.create_from_commandline (command, null, AppInfoCreateFlags.NONE);
            appinfo.launch_uris (null, null);
        } catch (GLib.Error e) {
            var dialog = new Granite.MessageDialog.with_image_from_icon_name (
                _("Unable To Launch Calendar"),
                _("The program \"io.elementary.calendar\" may not be installed"),
                "dialog-error"
            );
            dialog.show_error_details (e.message);
            dialog.response.connect ((_dialog, response) => _dialog.destroy ());
            dialog.present ();
        }
    }
}
