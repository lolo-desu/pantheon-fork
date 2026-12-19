/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure Cairo + PangoCairo renderer for Gala Kimpanel.
 * Shared verbatim between libkimpanel.so (Gala plugin) and gala-kimpanel-preview.
 */

namespace GalaKimpanel {

    public struct HitRect {
        public double x;
        public double y;
        public double w;
        public double h;

        public bool contains (double px, double py) {
            return w > 0.0 && h > 0.0 && px >= x && px <= x + w && py >= y && py <= y + h;
        }
    }

    public class PanelState : GLib.Object {
        public string preedit_text { get; set; default = ""; }
        public int preedit_caret { get; set; default = -1; }
        public string aux_text { get; set; default = ""; }

        public bool show_preedit { get; set; default = false; }
        public bool show_aux { get; set; default = false; }
        public bool show_lookup { get; set; default = false; }

        public string[] labels = {};
        public string[] texts = {};
        public bool has_prev { get; set; default = false; }
        public bool has_next { get; set; default = false; }
        public int cursor_index { get; set; default = -1; }
        // Fcitx5 CandidateLayoutHint: 0 = NotSet, 1 = Vertical, 2 = Horizontal
        public int layout_hint { get; set; default = 0; }

        public bool vertical_default { get; set; default = false; }
        public bool dark_mode { get; set; default = false; }
        public PantheonPlus.AccentPalette accent { get; set; default = PantheonPlus.AccentPalette.for_name ("blueberry"); }
        public string font_desc_str { get; set; default = "IBM Plex Sans 10.5"; }
        public double text_scaling_factor { get; set; default = 1.0; }
        public double font_size_override { get; set; default = 0.0; }
        public double panel_scale { get; set; default = 1.0; }
        public double pad_x_override { get; set; default = 0.0; }
        public double pad_y_override { get; set; default = 0.0; }
        public bool blur_enabled { get; set; default = false; }

        public int hovered_candidate { get; set; default = -1; }
        public bool hovered_prev { get; set; default = false; }
        public bool hovered_next { get; set; default = false; }

        public bool is_visible () {
            bool has_upper = (show_preedit && preedit_text.length > 0) ||
                             (show_aux && aux_text.length > 0);
            bool has_cands = show_lookup && texts.length > 0;
            return has_upper || has_cands;
        }

        public bool is_vertical () {
            if (layout_hint == 1) {
                return true;
            }
            if (layout_hint == 2) {
                return false;
            }
            return vertical_default;
        }
    }

    public class CandidateLayoutItem {
        public int index;
        public string label;
        public string text;
        public HitRect rect;
        public double label_w;
        public double label_h;
        public double label_baseline;
        public double text_w;
        public double text_h;
        public double text_baseline;
    }

    public class LayoutResult : GLib.Object {
        public double total_w;
        public double total_h;

        public double card_x;
        public double card_y;
        public double card_w;
        public double card_h;

        public bool has_upper;
        public bool has_preedit;
        public string preedit_text;
        public int preedit_caret_byte;
        public double preedit_x;
        public double preedit_y;
        public double preedit_w;
        public double preedit_h;
        public bool has_aux;
        public string aux_text;
        public double aux_x;
        public double aux_y;
        public double aux_w;
        public double aux_h;
        public double upper_x;
        public double upper_y;
        public double upper_w;
        public double upper_h;

        public bool has_candidates;
        public bool is_vertical;
        public GenericArray<CandidateLayoutItem> items = new GenericArray<CandidateLayoutItem> ();

        public bool show_pager;
        public HitRect prev_rect;
        public HitRect next_rect;

        public double font_size_pt;
        public Pango.FontDescription base_font;
        public Pango.FontDescription label_font;

        // Resolved live layout metrics (from ThemePalette + pantheon-plus settings)
        public double card_radius;
        public double card_pad;
        public double pill_radius;
        public double text_pad_x;
        public double text_pad_y;
        public double label_gap;
        public double item_gap_x;
        public double item_gap_y;
        public double row_gap;
        public double pager_btn_w;
        public double pager_btn_h;

        // Uniform reference line metrics & emoji scaling (eliminates emoji height jitter)
        public double ref_text_h;
        public double ref_baseline;
        public double emoji_scale;
    }

    public class PanelRenderer : GLib.Object {

        public static void rounded_rect_path (Cairo.Context cr, double x, double y, double w, double h, double r) {
            PantheonPlus.HiDpiUtils.rounded_rect (cr, x, y, w, h, r);
        }

        private static bool is_emoji_unichar (unichar ch) {
            return (ch >= 0x1F000 && ch <= 0x1FAFF) ||
                   (ch >= 0x2600 && ch <= 0x27BF) ||
                   (ch >= 0x2300 && ch <= 0x23FF) ||
                   (ch >= 0x2B00 && ch <= 0x2BFF) ||
                   ch == 0x200D || ch == 0x20E3 ||
                   ch == 0xFE0E || ch == 0xFE0F ||
                   ch == 0x3030 || ch == 0x303D ||
                   ch == 0x3297 || ch == 0x3299 ||
                   (ch >= 0xE0020 && ch <= 0xE007F);
        }

        private static Pango.Layout create_layout (
            Cairo.Context cr,
            Pango.FontDescription font,
            string text,
            double emoji_scale = 1.0
        ) {
            var layout = Pango.cairo_create_layout (cr);
            layout.set_font_description (font);
            layout.set_single_paragraph_mode (true);
            layout.set_text (text, -1);

            if (emoji_scale > 0.1 && emoji_scale < 0.995 && text.length > 0) {
                Pango.AttrList? attrs = null;
                int byte_idx = 0;
                int run_start = -1;
                unowned string s = text;
                unichar ch;
                while (s.get_next_char (ref byte_idx, out ch)) {
                    int char_start = byte_idx - ch.to_utf8 (null);
                    if (is_emoji_unichar (ch)) {
                        if (run_start < 0) {
                            run_start = char_start;
                        }
                    } else if (run_start >= 0) {
                        if (attrs == null) {
                            attrs = new Pango.AttrList ();
                        }
                        var attr = Pango.attr_scale_new (emoji_scale);
                        attr.start_index = (uint) run_start;
                        attr.end_index = (uint) char_start;
                        attrs.insert ((owned) attr);
                        run_start = -1;
                    }
                }
                if (run_start >= 0) {
                    if (attrs == null) {
                        attrs = new Pango.AttrList ();
                    }
                    var attr = Pango.attr_scale_new (emoji_scale);
                    attr.start_index = (uint) run_start;
                    attr.end_index = (uint) text.length;
                    attrs.insert ((owned) attr);
                }
                if (attrs != null) {
                    layout.set_attributes (attrs);
                }
            }

            return layout;
        }

        private static void draw_constrained_layout (
            Cairo.Context cr,
            Pango.Layout layout,
            double x,
            double box_y,
            double box_h,
            double ref_h,
            double eff_scale
        ) {
            int lw, lh;
            layout.get_pixel_size (out lw, out lh);
            double dh = (double) lh;
            if (dh > ref_h + 0.5 && ref_h > 4.0) {
                double s = ref_h / dh;
                double scaled_h = dh * s;
                double dy = snap_px (box_y + (box_h - scaled_h) * 0.5, eff_scale);
                cr.save ();
                cr.translate (x, dy);
                cr.scale (s, s);
                Pango.cairo_show_layout (cr, layout);
                cr.restore ();
            } else {
                double dy = snap_px (box_y + (box_h - dh) * 0.5, eff_scale);
                cr.move_to (x, dy);
                Pango.cairo_show_layout (cr, layout);
            }
        }

        private static void apply_crisp_font_options (Cairo.Context cr) {
            var opts = new Cairo.FontOptions ();
            opts.set_antialias (Cairo.Antialias.GRAY);
            opts.set_hint_style (Cairo.HintStyle.SLIGHT);
            opts.set_hint_metrics (Cairo.HintMetrics.ON);
            cr.set_font_options (opts);
        }

        private static double snap_px (double val, double scale) {
            if (scale <= 0.0) {
                return Math.round (val);
            }
            return Math.round (val * scale) / scale;
        }

        private static double crisp_stroke_width (double scale) {
            double s = (scale > 0.0) ? scale : 1.0;
            // Exact 1 physical px on 1.0x..1.5x, exact 2 physical px on 2.0x
            double phys_px = (s >= 1.75) ? Math.round (s) : 1.0;
            return phys_px / s;
        }

        public static LayoutResult compute_layout (PanelState state, double scale = 1.0) {
            var res = new LayoutResult ();
            double eff_scale = (scale > 0.0) ? scale : 1.0;

            // Scratch 1x1 surface configured at exact output device scale for Pango metrics
            var scratch_surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, 1, 1);
            scratch_surf.set_device_scale (eff_scale, eff_scale);
            var cr = new Cairo.Context (scratch_surf);
            apply_crisp_font_options (cr);

            var base_font = Pango.FontDescription.from_string (
                state.font_desc_str.length > 0 ? state.font_desc_str : "IBM Plex Sans 10.5"
            );
            if (state.font_size_override >= 7.0) {
                base_font.set_size ((int) Math.round (state.font_size_override * Pango.SCALE));
            } else if (base_font.get_size () <= 0) {
                base_font.set_size ((int) (10.5 * Pango.SCALE));
            }
            double pscale = (state.panel_scale > 0.0) ? state.panel_scale.clamp (0.65, 2.0) : 1.0;
            double tsf = (state.text_scaling_factor > 0.0) ? state.text_scaling_factor.clamp (0.5, 3.0) : 1.0;
            double base_size = (double) base_font.get_size ();
            double combined_scale = tsf * pscale;
            if (Math.fabs (combined_scale - 1.0) > 0.001) {
                base_size = Math.round (base_size * combined_scale);
                base_font.set_size ((int) base_size);
            }
            var label_font = base_font.copy ();
            label_font.set_size ((int) Math.round (base_size * ThemePalette.LABEL_SCALE));

            res.base_font = base_font;
            res.label_font = label_font;
            res.font_size_pt = base_size / (double) Pango.SCALE;

            // Resolve configurable card & padding geometry (strictly concentric!)
            res.pill_radius = Math.round (ThemePalette.PILL_RADIUS * Math.fmin (pscale, 1.35));
            res.card_pad = Math.round (ThemePalette.CARD_PAD * pscale);
            res.card_radius = res.card_pad + res.pill_radius;
            res.text_pad_x = (state.pad_x_override > 0.0)
                ? Math.round (state.pad_x_override.clamp (4.0, 36.0) * pscale)
                : Math.round (ThemePalette.TEXT_PAD_X * pscale);
            res.text_pad_y = (state.pad_y_override > 0.0)
                ? Math.round (state.pad_y_override.clamp (2.0, 24.0) * pscale)
                : Math.round (ThemePalette.TEXT_PAD_Y * pscale);
            res.label_gap = Math.round (ThemePalette.LABEL_GAP * pscale);
            res.item_gap_x = Math.round (ThemePalette.ITEM_GAP_X * pscale);
            res.item_gap_y = Math.round (ThemePalette.ITEM_GAP_Y * pscale);
            res.row_gap = Math.round (ThemePalette.ROW_GAP * pscale);
            res.pager_btn_w = Math.round (ThemePalette.PAGER_BTN_W * pscale);
            res.pager_btn_h = Math.round (ThemePalette.PAGER_BTN_H * pscale);

            // Fixed reference text height + emoji auto-scale factor so candidate panel height
            // NEVER jumps between pure-text candidates and emoji candidates.
            var ref_layout = create_layout (cr, base_font, "中Ag", 1.0);
            int rw, rh;
            ref_layout.get_pixel_size (out rw, out rh);
            res.ref_text_h = Math.fmax (12.0, (double) rh);
            res.ref_baseline = (double) ref_layout.get_baseline () / (double) Pango.SCALE;

            var emoji_ref = create_layout (cr, base_font, "😀", 1.0);
            int ew, eh;
            emoji_ref.get_pixel_size (out ew, out eh);
            if (eh > 0 && (double) eh > res.ref_text_h) {
                res.emoji_scale = ((res.ref_text_h / (double) eh) * 0.90).clamp (0.48, 0.94);
            } else {
                res.emoji_scale = 0.88;
            }

            var ref_lbl_layout = create_layout (cr, label_font, "1.", 1.0);
            int rlw, rlh;
            ref_lbl_layout.get_pixel_size (out rlw, out rlh);
            double fixed_content_h = Math.fmax (res.ref_text_h, (double) rlh);
            double fixed_pill_h = Math.ceil (fixed_content_h + res.text_pad_y * 2.0);

            // Upper row: Preedit and/or Aux (rendered side-by-side when both are active, e.g. Rime aux hints)
            res.has_preedit = false;
            res.preedit_text = "";
            res.preedit_caret_byte = -1;
            res.preedit_w = 0.0;
            res.preedit_h = 0.0;

            res.has_aux = false;
            res.aux_text = "";
            res.aux_w = 0.0;
            res.aux_h = 0.0;

            if (state.show_preedit && state.preedit_text.length > 0) {
                res.has_preedit = true;
                res.preedit_text = state.preedit_text;
                if (state.preedit_caret >= 0) {
                    int char_len = state.preedit_text.char_count ();
                    int clamped = state.preedit_caret.clamp (0, char_len);
                    res.preedit_caret_byte = state.preedit_text.index_of_nth_char (clamped);
                }
                var p_layout = create_layout (cr, base_font, res.preedit_text, res.emoji_scale);
                int pw, ph;
                p_layout.get_pixel_size (out pw, out ph);
                double pscale_clamp = ((double) ph > res.ref_text_h + 0.5) ? (res.ref_text_h / (double) ph) : 1.0;
                res.preedit_w = Math.ceil ((double) pw * pscale_clamp);
                res.preedit_h = res.ref_text_h;
            }

            if (state.show_aux && state.aux_text.length > 0) {
                res.has_aux = true;
                res.aux_text = state.aux_text;
                var a_layout = create_layout (cr, base_font, res.aux_text, res.emoji_scale);
                int aw, ah;
                a_layout.get_pixel_size (out aw, out ah);
                double ascale_clamp = ((double) ah > res.ref_text_h + 0.5) ? (res.ref_text_h / (double) ah) : 1.0;
                res.aux_w = Math.ceil ((double) aw * ascale_clamp);
                res.aux_h = res.ref_text_h;
            }

            const double AUX_GAP = 8.0;
            res.has_upper = res.has_preedit || res.has_aux;
            if (res.has_preedit && res.has_aux) {
                res.upper_w = res.preedit_w + AUX_GAP + res.aux_w;
                res.upper_h = Math.fmax (res.preedit_h, res.aux_h);
            } else if (res.has_preedit) {
                res.upper_w = res.preedit_w;
                res.upper_h = res.preedit_h;
            } else if (res.has_aux) {
                res.upper_w = res.aux_w;
                res.upper_h = res.aux_h;
            }

            // Candidates
            int n = state.show_lookup ? state.texts.length : 0;
            res.has_candidates = n > 0;
            res.is_vertical = state.is_vertical ();
            res.show_pager = res.has_candidates && (state.has_prev || state.has_next);

            double max_item_h = 0.0;
            double max_item_w = 0.0;
            double max_label_w = 0.0;

            for (int i = 0; i < n; i++) {
                var item = new CandidateLayoutItem ();
                item.index = i;
                item.label = (i < state.labels.length) ? state.labels[i].strip () : "";
                item.text = state.texts[i];

                if (item.label.length > 0) {
                    var ll = create_layout (cr, label_font, item.label);
                    int lw, lh;
                    ll.get_pixel_size (out lw, out lh);
                    item.label_w = (double) lw;
                    item.label_h = (double) lh;
                    item.label_baseline = (double) ll.get_baseline () / (double) Pango.SCALE;
                    if (item.label_w > max_label_w) {
                        max_label_w = item.label_w;
                    }
                } else {
                    item.label_w = 0.0;
                    item.label_h = 0.0;
                    item.label_baseline = 0.0;
                }

                var tl = create_layout (cr, base_font, item.text, res.emoji_scale);
                int tw, th;
                tl.get_pixel_size (out tw, out th);
                double tscale_clamp = ((double) th > res.ref_text_h + 0.5) ? (res.ref_text_h / (double) th) : 1.0;
                item.text_w = Math.ceil ((double) tw * tscale_clamp);
                item.text_h = Math.fmin ((double) th, res.ref_text_h);
                item.text_baseline = res.ref_baseline;

                double pill_h = fixed_pill_h;
                double content_w = item.text_w;
                if (item.label_w > 0.0) {
                    content_w += item.label_w + res.label_gap;
                }
                double pill_w = Math.ceil (content_w + res.text_pad_x * 2.0);

                item.rect = HitRect () { x = 0.0, y = 0.0, w = pill_w, h = pill_h };
                if (pill_h > max_item_h) {
                    max_item_h = pill_h;
                }
                if (pill_w > max_item_w) {
                    max_item_w = pill_w;
                }
                res.items.add (item);
            }

            // Compute card inner dimensions & item positions
            res.card_x = ThemePalette.SHADOW_LEFT;
            res.card_y = ThemePalette.SHADOW_TOP;

            double inner_x = res.card_x + res.card_pad;
            double cur_y = res.card_y + res.card_pad;
            double content_w = 0.0;

            if (res.has_upper) {
                // Align preedit/aux text horizontally with the first candidate's inner text padding
                double upper_pad_x = res.text_pad_x;
                double upper_pad_top = 3.0;
                double upper_pad_bottom = res.has_candidates ? 2.0 : 3.0;
                res.upper_x = inner_x + upper_pad_x;
                res.upper_y = cur_y + upper_pad_top;

                if (res.has_preedit) {
                    res.preedit_x = res.upper_x;
                    res.preedit_y = res.upper_y + (res.upper_h - res.preedit_h) * 0.5;
                }
                if (res.has_aux) {
                    res.aux_x = res.has_preedit ? (res.upper_x + res.preedit_w + AUX_GAP) : res.upper_x;
                    res.aux_y = res.upper_y + (res.upper_h - res.aux_h) * 0.5;
                }

                double upper_row_w = res.upper_w + upper_pad_x * 2.0;
                if (upper_row_w > content_w) {
                    content_w = upper_row_w;
                }
                cur_y += upper_pad_top + res.upper_h + upper_pad_bottom;
                if (res.has_candidates) {
                    cur_y += res.row_gap;
                }
            }

            if (res.has_candidates) {
                // Derive pager button size dynamically from candidate line height
                double line_h = max_item_h > 0.0
                    ? max_item_h
                    : (res.upper_h > 0.0 ? res.upper_h + res.text_pad_y * 2.0 : 28.0);
                double pager_h = Math.fmax (res.pager_btn_h, Math.round (line_h * 0.68));
                double pager_w = Math.fmax (res.pager_btn_w, Math.round (pager_h * 0.90));

                if (!res.is_vertical) {
                    // Horizontal candidate bar (default Pantheon 8 style)
                    double cur_x = inner_x;
                    for (int i = 0; i < res.items.length; i++) {
                        unowned CandidateLayoutItem item = res.items[i];
                        item.rect.x = cur_x;
                        item.rect.y = cur_y;
                        item.rect.h = max_item_h;
                        cur_x += item.rect.w;
                        if (i + 1 < res.items.length) {
                            cur_x += res.item_gap_x;
                        }
                    }

                    if (res.show_pager) {
                        cur_x += ThemePalette.PAGER_LEFT_MARGIN;
                        double pager_y = cur_y + Math.floor ((max_item_h - pager_h) * 0.5);
                        res.prev_rect = HitRect () {
                            x = cur_x,
                            y = pager_y,
                            w = pager_w,
                            h = pager_h
                        };
                        cur_x += pager_w + ThemePalette.PAGER_GAP;
                        res.next_rect = HitRect () {
                            x = cur_x,
                            y = pager_y,
                            w = pager_w,
                            h = pager_h
                        };
                        cur_x += pager_w + 2.0;
                    }

                    double row_w = cur_x - inner_x;
                    if (row_w > content_w) {
                        content_w = row_w;
                    }
                    cur_y += max_item_h;
                } else {
                    // Vertical candidate list
                    double col_w = Math.fmax (max_item_w, content_w);
                    if (res.show_pager) {
                        double pager_row_w = pager_w * 2.0 + ThemePalette.PAGER_GAP + res.text_pad_x * 2.0;
                        col_w = Math.fmax (col_w, pager_row_w);
                    }
                    col_w = Math.fmax (col_w, 120.0);

                    for (int i = 0; i < res.items.length; i++) {
                        unowned CandidateLayoutItem item = res.items[i];
                        item.rect.x = inner_x;
                        item.rect.y = cur_y;
                        item.rect.w = col_w;
                        item.rect.h = max_item_h;
                        cur_y += item.rect.h;
                        if (i + 1 < res.items.length) {
                            cur_y += res.item_gap_y;
                        }
                    }

                    if (res.show_pager) {
                        cur_y += 4.0;
                        double right_x = inner_x + col_w - 2.0;
                        res.next_rect = HitRect () {
                            x = right_x - pager_w,
                            y = cur_y,
                            w = pager_w,
                            h = pager_h
                        };
                        res.prev_rect = HitRect () {
                            x = res.next_rect.x - ThemePalette.PAGER_GAP - pager_w,
                            y = cur_y,
                            w = pager_w,
                            h = pager_h
                        };
                        cur_y += pager_h;
                    }

                    content_w = Math.fmax (content_w, col_w);
                }
            }

            // If pager is on the right in horizontal mode and upper row was wider, right-align pager cleanly
            if (res.has_candidates && !res.is_vertical && res.show_pager) {
                double right_edge = inner_x + content_w - 2.0;
                double delta = right_edge - (res.next_rect.x + res.next_rect.w);
                if (delta > 0.5) {
                    res.prev_rect.x += delta;
                    res.next_rect.x += delta;
                }
            }

            res.card_w = Math.ceil (content_w + res.card_pad * 2.0);
            res.card_h = Math.ceil ((cur_y - res.card_y) + res.card_pad);

            res.total_w = res.card_w + ThemePalette.SHADOW_LEFT + ThemePalette.SHADOW_RIGHT;
            res.total_h = res.card_h + ThemePalette.SHADOW_TOP + ThemePalette.SHADOW_BOTTOM;

            return res;
        }

        // Exact 1D Gaussian kernel for analytical feDropShadow parity with panel.svg
        private static double[] build_gaussian_kernel (double sigma, out int radius) {
            radius = (int) Math.ceil (sigma * 3.0);
            if (radius < 1) {
                radius = 1;
            }
            int len = radius * 2 + 1;
            double[] k = new double[len];
            double sum = 0.0;
            double denom = 2.0 * sigma * sigma;
            for (int i = -radius; i <= radius; i++) {
                double v = Math.exp (-(double) (i * i) / denom);
                k[i + radius] = v;
                sum += v;
            }
            for (int i = 0; i < len; i++) {
                k[i] /= sum;
            }
            return k;
        }

        private static void draw_gaussian_shadow (
            Cairo.Context cr,
            int buf_w,
            int buf_h,
            double card_x,
            double card_y,
            double card_w,
            double card_h,
            double radius,
            double dy,
            double sigma,
            double alpha
        ) {
            if (buf_w <= 0 || buf_h <= 0 || alpha <= 0.0) {
                return;
            }

            // Render crisp card alpha mask into an A8 surface at 1x logical resolution
            var mask = new Cairo.ImageSurface (Cairo.Format.A8, buf_w, buf_h);
            var mcr = new Cairo.Context (mask);
            mcr.set_operator (Cairo.Operator.SOURCE);
            mcr.set_source_rgba (0.0, 0.0, 0.0, 0.0);
            mcr.paint ();
            mcr.set_source_rgba (0.0, 0.0, 0.0, 1.0);
            rounded_rect_path (mcr, card_x, card_y + dy, card_w, card_h, radius);
            mcr.fill ();
            mask.flush ();

            int stride = mask.get_stride ();
            unowned uchar[] src = mask.get_data ();

            int krad;
            double[] kernel = build_gaussian_kernel (sigma, out krad);

            // Separable horizontal pass -> float temp buffer
            double[] tmp = new double[buf_w * buf_h];
            for (int y = 0; y < buf_h; y++) {
                int row_off = y * stride;
                int tmp_row = y * buf_w;
                for (int x = 0; x < buf_w; x++) {
                    double acc = 0.0;
                    for (int k = -krad; k <= krad; k++) {
                        int sx = x + k;
                        if (sx >= 0 && sx < buf_w) {
                            acc += (double) src[row_off + sx] * kernel[k + krad];
                        }
                    }
                    tmp[tmp_row + x] = acc;
                }
            }

            // Separable vertical pass -> write back scaled alpha into mask
            for (int y = 0; y < buf_h; y++) {
                int row_off = y * stride;
                for (int x = 0; x < buf_w; x++) {
                    double acc = 0.0;
                    for (int k = -krad; k <= krad; k++) {
                        int sy = y + k;
                        if (sy >= 0 && sy < buf_h) {
                            acc += tmp[sy * buf_w + x] * kernel[k + krad];
                        }
                    }
                    int v = (int) Math.round (acc * alpha);
                    src[row_off + x] = (uchar) v.clamp (0, 255);
                }
            }
            mask.mark_dirty ();

            cr.save ();
            cr.set_source_rgb (0.0, 0.0, 0.0);
            cr.mask_surface (mask, 0.0, 0.0);
            cr.restore ();
        }

        private static void draw_chevron (Cairo.Context cr, HitRect rect, bool is_prev, Rgba color, double alpha) {
            double cx = rect.x + rect.w * 0.5;
            double cy = rect.y + rect.h * 0.5;
            double scale_f = Math.fmax (1.0, rect.h / ThemePalette.PAGER_BTN_H);
            double dx = 1.9 * scale_f;
            double dy = 3.7 * scale_f;

            cr.save ();
            cr.set_source_rgba (color.r, color.g, color.b, color.a * alpha);
            cr.set_line_width (ThemePalette.CHEVRON_STROKE * Math.fmin (1.5, scale_f));
            cr.set_line_cap (Cairo.LineCap.ROUND);
            cr.set_line_join (Cairo.LineJoin.ROUND);

            cr.new_path ();
            if (is_prev) {
                cr.move_to (cx + dx, cy - dy);
                cr.line_to (cx - dx, cy);
                cr.line_to (cx + dx, cy + dy);
            } else {
                cr.move_to (cx - dx, cy - dy);
                cr.line_to (cx + dx, cy);
                cr.line_to (cx - dx, cy + dy);
            }
            cr.stroke ();
            cr.restore ();
        }

        public static void render (Cairo.Context cr, LayoutResult layout, PanelState state, double scale = 1.0) {
            var pal = ThemePalette.for_scheme (state.dark_mode, state.blur_enabled, state.accent);
            double eff_scale = (scale > 0.0) ? scale : 1.0;
            double sw = crisp_stroke_width (eff_scale);
            double half_sw = sw * 0.5;
            apply_crisp_font_options (cr);

            // 1. Clear surface to fully transparent
            cr.save ();
            cr.set_operator (Cairo.Operator.CLEAR);
            cr.paint ();
            cr.restore ();

            int buf_w = (int) Math.ceil (layout.total_w);
            int buf_h = (int) Math.ceil (layout.total_h);

            double card_x = snap_px (layout.card_x, eff_scale);
            double card_y = snap_px (layout.card_y, eff_scale);
            double card_w = snap_px (layout.card_x + layout.card_w, eff_scale) - card_x;
            double card_h = snap_px (layout.card_y + layout.card_h, eff_scale) - card_y;

            // 2. Dual-layer soft drop shadow matching panel.svg feDropShadow.
            // When frosted blur is active, clip out the card interior so the drop
            // shadow never darkens or muddies the translucent glass fill.
            cr.save ();
            if (state.blur_enabled) {
                cr.set_fill_rule (Cairo.FillRule.EVEN_ODD);
                cr.rectangle (0.0, 0.0, (double) buf_w, (double) buf_h);
                rounded_rect_path (cr, card_x, card_y, card_w, card_h, layout.card_radius);
                cr.clip ();
            }
            draw_gaussian_shadow (
                cr, buf_w, buf_h,
                card_x, card_y, card_w, card_h,
                layout.card_radius,
                ThemePalette.AMBIENT_DY, ThemePalette.AMBIENT_SIGMA, pal.shadow_ambient_alpha
            );
            draw_gaussian_shadow (
                cr, buf_w, buf_h,
                card_x, card_y, card_w, card_h,
                layout.card_radius,
                ThemePalette.CONTACT_DY, ThemePalette.CONTACT_SIGMA, pal.shadow_contact_alpha
            );
            cr.restore ();

            // 3. Card body fill (vertical gradient, concentric radius)
            var bg_pat = new Cairo.Pattern.linear (
                0.0, card_y,
                0.0, card_y + card_h
            );
            bg_pat.add_color_stop_rgba (0.0, pal.card_bg_top.r, pal.card_bg_top.g, pal.card_bg_top.b, pal.card_bg_top.a);
            bg_pat.add_color_stop_rgba (1.0, pal.card_bg_bottom.r, pal.card_bg_bottom.g, pal.card_bg_bottom.b, pal.card_bg_bottom.a);
            rounded_rect_path (cr, card_x, card_y, card_w, card_h, layout.card_radius);
            cr.set_source (bg_pat);
            cr.fill ();

            // 4. Card outer 1-physical-px crisp border
            rounded_rect_path (
                cr,
                card_x + half_sw, card_y + half_sw,
                card_w - sw, card_h - sw,
                layout.card_radius - half_sw
            );
            pal.card_border.apply (cr);
            cr.set_line_width (sw);
            cr.stroke ();

            // 5. Card inner 1-physical-px specular bevel
            double bevel_in = sw + half_sw;
            var bevel_pat = new Cairo.Pattern.linear (
                0.0, card_y + bevel_in,
                0.0, card_y + card_h - bevel_in
            );
            bevel_pat.add_color_stop_rgba (0.00, pal.card_bevel_top.r, pal.card_bevel_top.g, pal.card_bevel_top.b, pal.card_bevel_top.a);
            bevel_pat.add_color_stop_rgba (0.14, pal.card_bevel_mid.r, pal.card_bevel_mid.g, pal.card_bevel_mid.b, pal.card_bevel_mid.a);
            bevel_pat.add_color_stop_rgba (0.86, pal.card_bevel_mid.r, pal.card_bevel_mid.g, pal.card_bevel_mid.b, pal.card_bevel_mid.a);
            bevel_pat.add_color_stop_rgba (1.00, pal.card_bevel_bottom.r, pal.card_bevel_bottom.g, pal.card_bevel_bottom.b, pal.card_bevel_bottom.a);
            rounded_rect_path (
                cr,
                card_x + bevel_in, card_y + bevel_in,
                card_w - 3.0 * sw, card_h - 3.0 * sw,
                layout.card_radius - bevel_in
            );
            cr.set_source (bevel_pat);
            cr.set_line_width (sw);
            cr.stroke ();

            // 6. Upper Preedit & Aux row (Two-line mode)
            if (layout.has_upper) {
                if (layout.has_preedit) {
                    var p_layout = create_layout (cr, layout.base_font, layout.preedit_text, layout.emoji_scale);
                    pal.preedit_color.apply (cr);
                    double px = snap_px (layout.preedit_x, eff_scale);
                    double py = snap_px (layout.preedit_y, eff_scale);
                    draw_constrained_layout (cr, p_layout, px, py, layout.preedit_h, layout.ref_text_h, eff_scale);

                    // Crisp preedit caret beam
                    if (layout.preedit_caret_byte >= 0) {
                        Pango.Rectangle strong_pos, weak_pos;
                        p_layout.get_cursor_pos (layout.preedit_caret_byte, out strong_pos, out weak_pos);
                        double cx = snap_px (px + (double) strong_pos.x / (double) Pango.SCALE, eff_scale);
                        double cy = py;
                        double ch = layout.ref_text_h;
                        cr.save ();
                        pal.preedit_color.apply (cr);
                        cr.set_line_width (sw);
                        cr.move_to (cx + half_sw, cy + 1.0);
                        cr.line_to (cx + half_sw, cy + ch - 1.0);
                        cr.stroke ();
                        cr.restore ();
                    }
                }

                if (layout.has_aux) {
                    var a_layout = create_layout (cr, layout.base_font, layout.aux_text, layout.emoji_scale);
                    pal.aux_color.apply (cr);
                    double ax = snap_px (layout.aux_x, eff_scale);
                    double ay = snap_px (layout.aux_y, eff_scale);
                    draw_constrained_layout (cr, a_layout, ax, ay, layout.aux_h, layout.ref_text_h, eff_scale);
                }
            }

            // 7. Candidate items (Concentric R5 Blueberry highlight pill inside R11 card)
            for (int i = 0; i < layout.items.length; i++) {
                unowned CandidateLayoutItem item = layout.items[i];
                bool selected = (i == state.cursor_index);
                bool hovered = (!selected && i == state.hovered_candidate);

                double ix = snap_px (item.rect.x, eff_scale);
                double iy = snap_px (item.rect.y, eff_scale);
                double iw = snap_px (item.rect.x + item.rect.w, eff_scale) - ix;
                double ih = snap_px (item.rect.y + item.rect.h, eff_scale) - iy;

                if (selected) {
                    // Blueberry pill vertical gradient fill + exact physical-pixel border
                    var hl_pat = new Cairo.Pattern.linear (
                        0.0, iy + half_sw,
                        0.0, iy + ih - half_sw
                    );
                    hl_pat.add_color_stop_rgba (0.0, pal.pill_bg_top.r, pal.pill_bg_top.g, pal.pill_bg_top.b, pal.pill_bg_top.a);
                    hl_pat.add_color_stop_rgba (1.0, pal.pill_bg_bottom.r, pal.pill_bg_bottom.g, pal.pill_bg_bottom.b, pal.pill_bg_bottom.a);

                    rounded_rect_path (
                        cr,
                        ix + half_sw, iy + half_sw,
                        iw - sw, ih - sw,
                        layout.pill_radius - half_sw
                    );
                    cr.set_source (hl_pat);
                    cr.fill_preserve ();
                    pal.pill_border.apply (cr);
                    cr.set_line_width (sw);
                    cr.stroke ();

                    // Pill inner 1-physical-px specular bevel
                    var hl_bevel = new Cairo.Pattern.linear (
                        0.0, iy + bevel_in,
                        0.0, iy + ih - bevel_in
                    );
                    hl_bevel.add_color_stop_rgba (0.00, pal.pill_bevel_top.r, pal.pill_bevel_top.g, pal.pill_bevel_top.b, pal.pill_bevel_top.a);
                    hl_bevel.add_color_stop_rgba (0.18, pal.pill_bevel_mid.r, pal.pill_bevel_mid.g, pal.pill_bevel_mid.b, pal.pill_bevel_mid.a);
                    hl_bevel.add_color_stop_rgba (0.82, pal.pill_bevel_mid.r, pal.pill_bevel_mid.g, pal.pill_bevel_mid.b, pal.pill_bevel_mid.a);
                    hl_bevel.add_color_stop_rgba (1.00, pal.pill_bevel_bottom.r, pal.pill_bevel_bottom.g, pal.pill_bevel_bottom.b, pal.pill_bevel_bottom.a);
                    rounded_rect_path (
                        cr,
                        ix + bevel_in, iy + bevel_in,
                        iw - 3.0 * sw, ih - 3.0 * sw,
                        layout.pill_radius - bevel_in
                    );
                    cr.set_source (hl_bevel);
                    cr.set_line_width (sw);
                    cr.stroke ();
                } else if (hovered) {
                    rounded_rect_path (
                        cr,
                        ix, iy,
                        iw, ih,
                        layout.pill_radius
                    );
                    pal.hover_bg.apply (cr);
                    cr.fill ();
                }

                // Uniform baseline-aligned label + height-constrained candidate text
                double tx = snap_px (ix + layout.text_pad_x, eff_scale);
                double ref_y = snap_px (iy + (ih - layout.ref_text_h) * 0.5, eff_scale);

                if (item.label.length > 0) {
                    var ll = create_layout (cr, layout.label_font, item.label, 1.0);
                    double label_y = snap_px (ref_y + (layout.ref_baseline - item.label_baseline), eff_scale);
                    if (selected) {
                        pal.selected_label.apply (cr);
                    } else {
                        pal.normal_label.apply (cr);
                    }
                    cr.move_to (tx, label_y);
                    Pango.cairo_show_layout (cr, ll);
                    tx = snap_px (tx + item.label_w + layout.label_gap, eff_scale);
                }

                var tl = create_layout (cr, layout.base_font, item.text, layout.emoji_scale);
                if (selected) {
                    pal.selected_text.apply (cr);
                } else {
                    pal.normal_text.apply (cr);
                }
                draw_constrained_layout (cr, tl, tx, iy, ih, layout.ref_text_h, eff_scale);
            }

            // 8. Pager chevrons (< and >)
            if (layout.show_pager) {
                if (state.hovered_prev && state.has_prev) {
                    rounded_rect_path (
                        cr,
                        layout.prev_rect.x, layout.prev_rect.y,
                        layout.prev_rect.w, layout.prev_rect.h,
                        4.0
                    );
                    pal.hover_bg.apply (cr);
                    cr.fill ();
                }
                if (state.hovered_next && state.has_next) {
                    rounded_rect_path (
                        cr,
                        layout.next_rect.x, layout.next_rect.y,
                        layout.next_rect.w, layout.next_rect.h,
                        4.0
                    );
                    pal.hover_bg.apply (cr);
                    cr.fill ();
                }

                draw_chevron (cr, layout.prev_rect, true, pal.chevron_color, state.has_prev ? 1.0 : 0.28);
                draw_chevron (cr, layout.next_rect, false, pal.chevron_color, state.has_next ? 1.0 : 0.28);
            }
        }
    }
}
