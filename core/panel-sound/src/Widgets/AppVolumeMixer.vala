/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

public class Sound.Widgets.AppVolumeMixer : Gtk.Box {
    private unowned PulseAudioManager pam;
    private Gee.HashMap<uint32, AppVolumeRow> rows;
    private Gee.HashMap<uint32, AppStream> tracked_streams;
    private Gee.HashMap<uint32, ulong> removed_handlers;
    private Gtk.Box rows_box;
    private ulong new_stream_handler_id = 0;

    public AppVolumeMixer () {
        Object (
            orientation: Gtk.Orientation.VERTICAL,
            spacing: 0
        );
    }

    class construct {
        set_css_name ("app-volume-mixer");
    }

    private static string get_header_title () {
        foreach (unowned string lang in Intl.get_language_names ()) {
            if (lang.has_prefix ("zh")) {
                return "应用音量";
            }
            if (lang == "C" || lang == "POSIX" || lang.has_prefix ("en")) {
                break;
            }
        }
        return _("App Volumes");
    }

    construct {
        rows = new Gee.HashMap<uint32, AppVolumeRow> ();
        tracked_streams = new Gee.HashMap<uint32, AppStream> ();
        removed_handlers = new Gee.HashMap<uint32, ulong> ();

        var separator = new Gtk.Separator (Gtk.Orientation.HORIZONTAL);

        var header_label = new Gtk.Label (get_header_title ()) {
            halign = Gtk.Align.START,
            xalign = 0
        };
        header_label.add_css_class (Granite.CssClass.DIM);
        header_label.add_css_class (Granite.CssClass.SMALL);
        header_label.add_css_class ("app-mixer-header");

        rows_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
            hexpand = true
        };

        var scrolled = new Gtk.ScrolledWindow () {
            child = rows_box,
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            vscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
            propagate_natural_height = true,
            max_content_height = 220,
            margin_bottom = 4
        };

        append (separator);
        append (header_label);
        append (scrolled);

        pam = PulseAudioManager.get_default ();
        new_stream_handler_id = pam.new_app_stream.connect (add_stream);

        foreach (var stream in pam.get_app_streams ()) {
            add_stream (stream);
        }

        update_visibility ();
    }

    public override void dispose () {
        if (new_stream_handler_id != 0 && pam != null) {
            SignalHandler.disconnect (pam, new_stream_handler_id);
            new_stream_handler_id = 0;
        }

        foreach (var entry in removed_handlers.entries) {
            AppStream? stream = tracked_streams[entry.key];
            if (stream != null && entry.value != 0) {
                SignalHandler.disconnect (stream, entry.value);
            }
        }
        removed_handlers.clear ();
        tracked_streams.clear ();
        rows.clear ();

        base.dispose ();
    }

    private void add_stream (AppStream stream) {
        if (rows.has_key (stream.index)) {
            return;
        }

        var row = new AppVolumeRow (stream);
        rows[stream.index] = row;
        rows_box.append (row);

        uint32 stream_index = stream.index;
        ulong handler_id = stream.removed.connect (() => {
            remove_stream (stream_index);
        });
        tracked_streams[stream_index] = stream;
        removed_handlers[stream_index] = handler_id;

        update_visibility ();
    }

    private void remove_stream (uint32 index) {
        ulong handler_id = 0;
        AppStream? stream = null;
        bool has_handler = removed_handlers.unset (index, out handler_id);
        bool has_stream = tracked_streams.unset (index, out stream);
        if (has_handler && has_stream && stream != null && handler_id != 0) {
            SignalHandler.disconnect (stream, handler_id);
        }

        AppVolumeRow? row = null;
        if (rows.unset (index, out row) && row != null) {
            if (row.get_parent () == rows_box) {
                rows_box.remove (row);
            }
        }
        update_visibility ();
    }

    private void update_visibility () {
        visible = rows.size > 0;
    }
}
