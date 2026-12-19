/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Standalone HiDPI visual verification renderer using the EXACT same
 * PanelRenderer and ThemePalette compiled into libkimpanel.so.
 */

namespace GalaKimpanel {

    private static PanelState make_sample_state (bool dark, bool two_line) {
        var st = new PanelState ();
        st.dark_mode = dark;
        st.font_desc_str = "IBM Plex Sans 10.5";
        st.show_lookup = true;
        st.labels = { "1.", "2.", "3.", "4.", "5." };
        st.texts = { "中文输入", "中文", "中文字体", "中国", "中心" };
        st.has_prev = true;
        st.has_next = true;
        st.cursor_index = 0;
        st.layout_hint = 2; // Horizontal

        if (two_line) {
            st.show_preedit = true;
            st.preedit_text = "zhong wen shu ru";
            st.preedit_caret = 16;
        } else {
            st.show_preedit = false;
            st.show_aux = false;
        }
        return st;
    }

    private static void draw_caption (Cairo.Context cr, double x, double y, string text, bool on_dark) {
        var layout = Pango.cairo_create_layout (cr);
        var fd = Pango.FontDescription.from_string ("IBM Plex Sans Medium 9.5");
        layout.set_font_description (fd);
        layout.set_text (text, -1);
        if (on_dark) {
            cr.set_source_rgba (0.88, 0.90, 0.94, 0.88);
        } else {
            cr.set_source_rgba (0.20, 0.22, 0.26, 0.82);
        }
        cr.move_to (x, y);
        Pango.cairo_show_layout (cr, layout);
    }

    public static int main (string[] args) {
        string out_path = args.length > 1
            ? args[1]
            : "gala-kimpanel-preview.png";

        // Render at 2x HiDPI (or 1.25x if requested) for razor-sharp visual inspection
        double scale = (args.length > 2) ? double.parse (args[2]) : 2.0;
        if (scale <= 0.0) {
            scale = 2.0;
        }

        var st_single_light = make_sample_state (false, false);
        var st_two_light = make_sample_state (false, true);
        var st_single_dark = make_sample_state (true, false);
        var st_two_dark = make_sample_state (true, true);

        var lay_sl = PanelRenderer.compute_layout (st_single_light, scale);
        var lay_tl = PanelRenderer.compute_layout (st_two_light, scale);
        var lay_sd = PanelRenderer.compute_layout (st_single_dark, scale);
        var lay_td = PanelRenderer.compute_layout (st_two_dark, scale);

        double col_w = Math.fmax (
            Math.fmax (lay_sl.total_w, lay_tl.total_w),
            Math.fmax (lay_sd.total_w, lay_td.total_w)
        ) + 48.0;

        double row1_h = Math.fmax (lay_sl.total_h, lay_sd.total_h);
        double row2_h = Math.fmax (lay_tl.total_h, lay_td.total_h);

        double logical_w = Math.ceil (col_w * 2.0);
        double logical_h = Math.ceil (28.0 + 22.0 + row1_h + 24.0 + 22.0 + row2_h + 24.0);

        int phys_w = (int) Math.ceil (logical_w * scale);
        int phys_h = (int) Math.ceil (logical_h * scale);

        var surface = new Cairo.ImageSurface (Cairo.Format.ARGB32, phys_w, phys_h);
        surface.set_device_scale (scale, scale);
        var cr = new Cairo.Context (surface);

        // Left half: Light Pantheon wallpaper/surface backdrop
        var light_bg = new Cairo.Pattern.linear (0.0, 0.0, 0.0, logical_h);
        light_bg.add_color_stop_rgb (0.0, 0.91, 0.93, 0.95);
        light_bg.add_color_stop_rgb (1.0, 0.85, 0.88, 0.91);
        cr.set_source (light_bg);
        cr.rectangle (0.0, 0.0, col_w, logical_h);
        cr.fill ();

        // Right half: Dark Pantheon backdrop
        var dark_bg = new Cairo.Pattern.linear (0.0, 0.0, 0.0, logical_h);
        dark_bg.add_color_stop_rgb (0.0, 0.13, 0.14, 0.16);
        dark_bg.add_color_stop_rgb (1.0, 0.10, 0.11, 0.13);
        cr.set_source (dark_bg);
        cr.rectangle (col_w, 0.0, col_w, logical_h);
        cr.fill ();

        // Subtle center divider
        cr.set_source_rgba (0.5, 0.5, 0.5, 0.25);
        cr.set_line_width (1.0);
        cr.move_to (col_w + 0.5, 0.0);
        cr.line_to (col_w + 0.5, logical_h);
        cr.stroke ();

        double left_pad = 24.0;
        double y1_label = 22.0;
        double y1_card = y1_label + 20.0;
        double y2_label = y1_card + row1_h + 18.0;
        double y2_card = y2_label + 20.0;

        // Labels
        draw_caption (cr, left_pad + 14.0, y1_label, "Pantheon Light · Single-Line (Wayland Inline Preedit · R11 / 6px / R5)", false);
        draw_caption (cr, left_pad + 14.0, y2_label, "Pantheon Light · Two-Line (Preedit + Candidates)", false);
        draw_caption (cr, col_w + left_pad + 14.0, y1_label, "Pantheon Dark · Single-Line (Wayland Inline Preedit · R11 / 6px / R5)", true);
        draw_caption (cr, col_w + left_pad + 14.0, y2_label, "Pantheon Dark · Two-Line (Preedit + Candidates)", true);

        // Render each popup onto its own offscreen HiDPI surface and composite cleanly
        render_card_at (cr, lay_sl, st_single_light, left_pad, y1_card, scale);
        render_card_at (cr, lay_tl, st_two_light, left_pad, y2_card, scale);
        render_card_at (cr, lay_sd, st_single_dark, col_w + left_pad, y1_card, scale);
        render_card_at (cr, lay_td, st_two_dark, col_w + left_pad, y2_card, scale);

        var status = surface.write_to_png (out_path);
        if (status != Cairo.Status.SUCCESS) {
            stderr.printf ("Failed to write PNG to %s: %s\n", out_path, status.to_string ());
            return 1;
        }
        stdout.printf (
            "Rendered %s (%dx%d @ %.2fx) | single=%.0fx%.0f (card %.0fx%.0f) | two=%.0fx%.0f (card %.0fx%.0f)\n",
            out_path, phys_w, phys_h, scale,
            lay_sl.total_w, lay_sl.total_h, lay_sl.card_w, lay_sl.card_h,
            lay_tl.total_w, lay_tl.total_h, lay_tl.card_w, lay_tl.card_h
        );
        return 0;
    }

    private static void render_card_at (
        Cairo.Context dst,
        LayoutResult layout,
        PanelState state,
        double x,
        double y,
        double scale
    ) {
        int pw = (int) Math.ceil (layout.total_w * scale);
        int ph = (int) Math.ceil (layout.total_h * scale);
        var card_surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, pw, ph);
        card_surf.set_device_scale (scale, scale);
        var ccr = new Cairo.Context (card_surf);
        PanelRenderer.render (ccr, layout, state, scale);

        dst.save ();
        dst.set_source_surface (card_surf, x, y);
        dst.paint ();
        dst.restore ();
    }
}
