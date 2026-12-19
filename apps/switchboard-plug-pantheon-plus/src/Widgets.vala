/*
 * Widgets.vala — Native elementary OS 8 Switchboard UI primitives (GTK4 + Granite 7).
 * Uses Switchboard.SettingsPage, Granite.HeaderLabel, and elementary's native
 * .boxed-list ListBox styling so every row matches built-in System Settings plugs.
 */

namespace PantheonPlusPlug {

    public class Page : Switchboard.SettingsPage {
        public Gtk.Box body { get; private set; }

        public Page (string page_title, string page_desc, string icon_name, string? section_header = null) {
            Object (
                title: page_title,
                description: page_desc,
                icon: new ThemedIcon (icon_name),
                header: section_header,
                show_end_title_buttons: true
            );

            body = new Gtk.Box (Gtk.Orientation.VERTICAL, 18) {
                margin_start = 18,
                margin_end = 18,
                margin_top = 12,
                margin_bottom = 24,
                hexpand = true
            };
            this.child = body;
        }

        public Gtk.ListBox add_section (string heading, string? secondary = null) {
            var section = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);

            var hdr = new Granite.HeaderLabel (heading) {
                size = Granite.HeaderLabel.Size.H3,
                halign = Gtk.Align.START
            };
            if (secondary != null && secondary.length > 0) {
                hdr.secondary_text = secondary;
            }
            section.append (hdr);

            var list = new Gtk.ListBox () {
                selection_mode = Gtk.SelectionMode.NONE,
                show_separators = true
            };
            list.add_css_class ("boxed-list");
            section.append (list);

            body.append (section);
            return list;
        }
    }

    public class UiHelpers {
        public static Gtk.ListBoxRow make_row (string title, string? subtitle, Gtk.Widget control) {
            var hbox = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
                margin_start = 12,
                margin_end = 12,
                margin_top = 10,
                margin_bottom = 10,
                hexpand = true
            };

            var vbox = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
                hexpand = true,
                valign = Gtk.Align.CENTER
            };

            var title_lbl = new Gtk.Label (title) {
                xalign = 0.0f,
                wrap = true
            };
            title_lbl.add_css_class ("title");
            vbox.append (title_lbl);

            if (subtitle != null && subtitle.length > 0) {
                var sub_lbl = new Gtk.Label (subtitle) {
                    xalign = 0.0f,
                    wrap = true
                };
                sub_lbl.add_css_class ("subtitle");
                sub_lbl.add_css_class (Granite.CssClass.DIM);
                sub_lbl.add_css_class (Granite.CssClass.SMALL);
                vbox.append (sub_lbl);
            }

            control.valign = Gtk.Align.CENTER;
            control.halign = Gtk.Align.END;

            hbox.append (vbox);
            hbox.append (control);

            var row = new Gtk.ListBoxRow () {
                activatable = false,
                selectable = false,
                child = hbox
            };
            return row;
        }

        public static Gtk.Switch add_switch_row (
            Gtk.ListBox list,
            string title,
            string? subtitle = null
        ) {
            var sw = new Gtk.Switch () {
                valign = Gtk.Align.CENTER
            };
            list.append (make_row (title, subtitle, sw));
            return sw;
        }

        public static Gtk.DropDown add_dropdown_row (
            Gtk.ListBox list,
            string title,
            string[] labels,
            string? subtitle = null
        ) {
            var model = new Gtk.StringList (labels);
            var dd = new Gtk.DropDown (model, null) {
                valign = Gtk.Align.CENTER
            };
            list.append (make_row (title, subtitle, dd));
            return dd;
        }

        public static Gtk.Scale add_scale_row (
            Gtk.ListBox list,
            string title,
            double lo,
            double hi,
            double step,
            int digits,
            out Gtk.Label value_lbl,
            string? subtitle = null
        ) {
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
                valign = Gtk.Align.CENTER
            };
            var adj = new Gtk.Adjustment (lo, lo, hi, step, step * 2.0, 0.0);
            var scale = new Gtk.Scale (Gtk.Orientation.HORIZONTAL, adj) {
                digits = digits,
                draw_value = false,
                width_request = 160
            };
            value_lbl = new Gtk.Label ("") {
                width_chars = 7,
                xalign = 1.0f
            };
            value_lbl.add_css_class (Granite.CssClass.DIM);
            value_lbl.add_css_class (Granite.CssClass.NUMERIC);

            box.append (scale);
            box.append (value_lbl);
            list.append (make_row (title, subtitle, box));
            return scale;
        }

        public static Gtk.ListBoxRow make_status_row (string title, string detail, string state_text, string? css_class) {
            var lbl = new Gtk.Label (state_text) {
                valign = Gtk.Align.CENTER,
                halign = Gtk.Align.END
            };
            if (css_class != null && css_class.length > 0) {
                lbl.add_css_class (css_class);
            }
            return make_row (title, detail, lbl);
        }
    }
}
