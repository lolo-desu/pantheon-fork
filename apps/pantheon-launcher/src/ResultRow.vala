/*
 * Copyright (C) 2026 Milo / Pantheon Plus
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace PantheonLauncher {

    public class ResultRow : Gtk.Box {
        public SearchItem item { get; private set; }
        public int row_index { get; private set; }
        public Gtk.Button? context_btn { get; private set; default = null; }
        private GenericArray<ContextOption>? _context_options = null;
        public GenericArray<ContextOption>? context_options {
            get { return _context_options; }
        }
        public bool context_probed { get; set; default = false; }

        public signal void activated (int index);
        public signal void context_requested (int index);
        public signal void pointer_entered (int index);

        public ResultRow (
            SearchItem item,
            int index
        ) {
            Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 0);
            this.item = item;
            this.row_index = index;

            add_css_class ("launcher-row");
            if (item.is_notice) {
                add_css_class ("launcher-notice-row");
            }
            hexpand = true;

            // 1. Single unified 32px icon slot: primary item icon at 32px,
            //    or centered 20px symbolic category icon when item.icon is absent.
            var icon_slot = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            icon_slot.width_request = 32;
            icon_slot.height_request = 32;
            icon_slot.hexpand = false;
            icon_slot.halign = Gtk.Align.START;
            icon_slot.valign = Gtk.Align.CENTER;
            icon_slot.margin_end = 12;

            Gtk.Image? primary_img = null;
            if (item.icon != null) {
                primary_img = build_icon_widget (item.icon, 32, true);
                if (primary_img != null) {
                    primary_img.add_css_class ("launcher-app-icon");
                }
            }
            if (primary_img == null && item.category_icon != null) {
                primary_img = build_icon_widget (item.category_icon, 20, false);
                if (primary_img != null) {
                    primary_img.add_css_class ("launcher-cat-icon");
                }
            }
            if (primary_img != null) {
                primary_img.hexpand = false;
                primary_img.halign = Gtk.Align.CENTER;
                primary_img.valign = Gtk.Align.CENTER;
                primary_img.width_request = 32;
                icon_slot.append (primary_img);
            }
            append (icon_slot);

            // 2. Title + clean single-line .dim-label subtitle
            var info_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1);
            info_box.hexpand = true;
            info_box.valign = Gtk.Align.CENTER;
            append (info_box);

            var title_lbl = new Gtk.Label (normalize_single_line (item.name));
            title_lbl.add_css_class ("launcher-row-title");
            title_lbl.xalign = 0.0f;
            title_lbl.single_line_mode = true;
            title_lbl.ellipsize = Pango.EllipsizeMode.END;
            info_box.append (title_lbl);

            string desc = format_subtitle (item);
            if (desc.length > 0) {
                var desc_lbl = new Gtk.Label (desc);
                desc_lbl.add_css_class ("dim-label");
                desc_lbl.add_css_class ("launcher-row-desc");
                desc_lbl.xalign = 0.0f;
                desc_lbl.single_line_mode = true;
                desc_lbl.ellipsize = Pango.EllipsizeMode.END;
                info_box.append (desc_lbl);
            }

            // 3. Context button (strictly hidden by default; revealed only when
            //    pop-launcher returns >= 1 context options so zero blank space is wasted)
            //    + uniform neutral elementary keycap shortcut label
            if (!item.is_notice) {
                var btn = new Gtk.Button.from_icon_name ("view-more-symbolic");
                btn.add_css_class ("flat");
                btn.add_css_class ("image-button");
                btn.add_css_class ("launcher-ctx-btn");
                btn.focusable = false;
                btn.visible = false;
                btn.valign = Gtk.Align.CENTER;
                btn.margin_start = 6;
                btn.tooltip_text = I18n.tr ("More actions (Ctrl+Enter)", "更多操作 (Ctrl+Enter)");
                btn.clicked.connect (() => {
                    context_requested (row_index);
                });
                context_btn = btn;
                append (btn);

                if (index >= 0 && index < 9) {
                    var shortcut = new Gtk.Label ("Ctrl + %d".printf (index + 1));
                    shortcut.add_css_class ("launcher-shortcut-label");
                    shortcut.xalign = 1.0f;
                    shortcut.valign = Gtk.Align.CENTER;
                    shortcut.margin_start = 8;
                    append (shortcut);
                }

                // Single-click activates immediately (BUBBLE phase so ctx_btn claims its own clicks)
                var left_click = new Gtk.GestureClick ();
                left_click.button = Gdk.BUTTON_PRIMARY;
                left_click.propagation_phase = Gtk.PropagationPhase.BUBBLE;
                left_click.released.connect ((n_press, x, y) => {
                    if (n_press >= 1 && x >= 0 && y >= 0 && x <= get_width () && y <= get_height ()) {
                        activated (row_index);
                    }
                });
                add_controller (left_click);

                // Right-click opens context menu when this row actually has context options
                var right_click = new Gtk.GestureClick ();
                right_click.button = Gdk.BUTTON_SECONDARY;
                right_click.propagation_phase = Gtk.PropagationPhase.BUBBLE;
                right_click.pressed.connect ((n_press, x, y) => {
                    context_requested (row_index);
                });
                add_controller (right_click);

                // Hover tracking (gated in LauncherWindow by pointer movement > 2px)
                var motion = new Gtk.EventControllerMotion ();
                motion.enter.connect ((x, y) => {
                    pointer_entered (row_index);
                });
                motion.motion.connect ((x, y) => {
                    pointer_entered (row_index);
                });
                add_controller (motion);
            }
        }

        public void set_context_options (GenericArray<ContextOption>? opts) {
            _context_options = (opts != null && opts.length > 0) ? opts : null;
            if (context_btn != null) {
                context_btn.visible = (_context_options != null);
            }
        }

        public void set_selected (bool selected) {
            if (selected) {
                add_css_class ("selected");
            } else {
                remove_css_class ("selected");
            }
        }

        private static string format_subtitle (SearchItem item) {
            return normalize_single_line (item.description);
        }

        private static string normalize_single_line (string raw) {
            string trimmed = raw.strip ();
            if (trimmed.length == 0) {
                return "";
            }
            if (!trimmed.contains ("\n") && !trimmed.contains ("\r")) {
                return trimmed;
            }
            var sb = new StringBuilder ();
            bool first = true;
            foreach (unowned string part in trimmed.split ("\n")) {
                string clean = part.replace ("\r", "").strip ();
                if (clean.length == 0) {
                    continue;
                }
                if (!first) {
                    sb.append (" · ");
                }
                sb.append (clean);
                first = false;
            }
            return sb.str;
        }

        private static Gtk.Image? build_icon_widget (IconSource src, int pixel_size, bool allow_fallback) {
            var img = new Gtk.Image ();
            img.pixel_size = pixel_size;

            if (src.kind == IconKind.MIME) {
                var gicon = ContentType.get_icon (src.value);
                if (gicon != null) {
                    img.set_from_gicon (gicon);
                    return img;
                }
                if (allow_fallback) {
                    img.set_from_icon_name ("application-x-executable");
                    return img;
                }
                return null;
            }

            if (src.kind == IconKind.NAME) {
                string name = src.value.strip ();
                if (name.length == 0) {
                    return null;
                }

                // Direct filesystem path (e.g. /usr/share/pixmaps/foo.png)
                if (name.has_prefix ("/") && FileUtils.test (name, FileTest.IS_REGULAR)) {
                    try {
                        var tex = Gdk.Texture.from_filename (name);
                        img.set_from_paintable (tex);
                        return img;
                    } catch (Error e) {
                        // Fall through to theme lookup / fallback
                    }
                }

                var display = Gdk.Display.get_default ();
                if (display != null) {
                    var theme = Gtk.IconTheme.get_for_display (display);

                    // For category icons, prefer crisp monochrome symbolic variants first
                    if (!allow_fallback) {
                        if (!name.has_suffix ("-symbolic")) {
                            string sym = name + "-symbolic";
                            if (theme.has_icon (sym)) {
                                img.set_from_icon_name (sym);
                                return img;
                            }
                        }
                        string? cat_alias = resolve_icon_alias (name);
                        if (cat_alias != null && theme.has_icon (cat_alias)) {
                            img.set_from_icon_name (cat_alias);
                            return img;
                        }
                    }

                    if (theme.has_icon (name)) {
                        img.set_from_icon_name (name);
                        return img;
                    }

                    // Common Pop!_OS icon name aliases in elementary icon theme
                    string? alias = resolve_icon_alias (name);
                    if (alias != null && theme.has_icon (alias)) {
                        img.set_from_icon_name (alias);
                        return img;
                    }

                    // Try stripping image extension if a desktop file specifies "foo.png"
                    string stripped = strip_icon_extension (name);
                    if (stripped != name && theme.has_icon (stripped)) {
                        img.set_from_icon_name (stripped);
                        return img;
                    }
                }

                if (allow_fallback) {
                    img.set_from_icon_name ("application-x-executable");
                    return img;
                }
                return null;
            }

            return null;
        }

        private static string? resolve_icon_alias (string name) {
            switch (name) {
                case "new-window-symbolic":
                    return "window-new-symbolic";
                case "focus-windows-symbolic":
                    return "view-grid-symbolic";
                case "system-search":
                    return "system-search-symbolic";
                case "accessories-calculator":
                    return "accessories-calculator-symbolic";
                case "system-file-manager":
                    return "folder-symbolic";
                default:
                    return null;
            }
        }

        private static string strip_icon_extension (string name) {
            string lower = name.down ();
            if (lower.has_suffix (".png") || lower.has_suffix (".svg") || lower.has_suffix (".xpm")) {
                return name.substring (0, name.length - 4);
            }
            return name;
        }
    }
}
