/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Crisp fractional-HiDPI (1.25x / 1.5x / 2.0x) Clutter/Cairo widgets for
 * gala-snip: resize handles, dimension pill, cursor magnifier loupe,
 * elementary OS 8 floating action toolbar, and subtle edge vignette pulse.
 */

namespace GalaSnip {

    public enum ToolbarAction {
        NONE = -1,
        PIN = 0,
        EDIT = 1,
        SAVE = 2,
        CANCEL = 3,
        COPY = 4
    }

    public struct BoxRect {
        public double x;
        public double y;
        public double w;
        public double h;

        public bool contains (double px, double py) {
            return w > 0.0 && h > 0.0 && px >= x && px <= x + w && py >= y && py <= y + h;
        }
    }

    /**
     * Typography and locale helpers reading org.gnome.desktop.interface
     * (font-name, monospace-font-name, text-scaling-factor) with graceful fallback.
     */
    internal class OverlayTypography {
        public static bool is_zh_locale () {
            unowned string[] langs = Intl.get_language_names ();
            if (langs.length > 0 && langs[0] != null) {
                return langs[0].ascii_down ().has_prefix ("zh");
            }
            unowned string? env = Environment.get_variable ("LC_MESSAGES")
                ?? Environment.get_variable ("LC_ALL")
                ?? Environment.get_variable ("LANG");
            return env != null && env.ascii_down ().has_prefix ("zh");
        }

        private static string extract_family (string font_str, string fallback) {
            if (font_str.strip ().length == 0) {
                return fallback;
            }
            var desc = Pango.FontDescription.from_string (font_str);
            unowned string? fam = desc.get_family ();
            if (fam != null && fam.strip ().length > 0) {
                return fam.strip ();
            }
            return fallback;
        }

        public static void read_interface_fonts (
            out string sans_family,
            out string mono_family,
            out double text_scale
        ) {
            sans_family = "Sans";
            mono_family = "Monospace";
            text_scale = 1.0;

            unowned var schema_source = SettingsSchemaSource.get_default ();
            if (schema_source == null) {
                return;
            }
            var schema = schema_source.lookup ("org.gnome.desktop.interface", true);
            if (schema == null) {
                return;
            }

            var settings = new GLib.Settings ("org.gnome.desktop.interface");
            if (schema.has_key ("font-name")) {
                sans_family = extract_family (settings.get_string ("font-name"), "Sans");
            }
            if (schema.has_key ("monospace-font-name")) {
                mono_family = extract_family (settings.get_string ("monospace-font-name"), "Monospace");
            }
            if (schema.has_key ("text-scaling-factor")) {
                double factor = settings.get_double ("text-scaling-factor");
                if (factor > 0.0) {
                    text_scale = factor.clamp (0.5, 3.0);
                }
            }
        }

        public static Pango.FontDescription make_font (
            string family,
            double base_pt,
            double text_scale,
            Pango.Weight weight = Pango.Weight.NORMAL
        ) {
            var desc = new Pango.FontDescription ();
            desc.set_family (family);
            desc.set_weight (weight);
            desc.set_size ((int) Math.round (base_pt * text_scale * (double) Pango.SCALE));
            return desc;
        }

        public static void measure_text (
            Pango.FontDescription desc,
            string text,
            out int width,
            out int height
        ) {
            var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, 1, 1);
            var cr = new Cairo.Context (surf);
            var layout = Pango.cairo_create_layout (cr);
            layout.set_font_description (desc);
            layout.set_single_paragraph_mode (true);
            layout.set_text (text, -1);
            layout.get_pixel_size (out width, out height);
        }
    }

    /**
     * Base actor for crisp 1:1 physical-pixel Gala.Drawing.Canvas overlays.
     */
    public abstract class SharpCanvasActor : Clutter.Actor {
        protected Gala.Drawing.Canvas canvas;
        protected float cur_scale = 1.0f;
        protected int cur_w = 0;
        protected int cur_h = 0;
        public PantheonPlus.AccentPalette accent { get; set; default = PantheonPlus.AccentPalette.for_name ("blueberry"); }

        protected SharpCanvasActor () {
            reactive = false;
            visible = false;
            set_content_scaling_filters (Clutter.ScalingFilter.NEAREST, Clutter.ScalingFilter.NEAREST);

            canvas = new Gala.Drawing.Canvas ();
            canvas.draw.connect ((cr, w, h) => {
                cr.save ();
                cr.set_operator (Cairo.Operator.CLEAR);
                cr.paint ();
                cr.restore ();
                draw_content (cr, w, h);
            });
            content = canvas;
        }

        protected abstract void draw_content (Cairo.Context cr, int width, int height);

        public void configure_geometry (int logical_w, int logical_h, float scale) {
            float sc = scale > 0.0f ? scale : 1.0f;
            int q = PantheonPlus.HiDpiUtils.alignment_quantum (sc);
            int aw = PantheonPlus.HiDpiUtils.align_up (int.max (1, logical_w), q);
            int ah = PantheonPlus.HiDpiUtils.align_up (int.max (1, logical_h), q);

            bool scale_changed = Math.fabsf (sc - cur_scale) > 0.001f;
            bool size_changed = (aw != cur_w || ah != cur_h);
            bool redrawn = false;

            if (scale_changed) {
                bool had_size = (cur_w > 0 && cur_h > 0);
                cur_scale = sc;
                canvas.set_scale_factor (sc);
                if (had_size && !size_changed) {
                    redrawn = true;
                }
            }
            if (size_changed) {
                cur_w = aw;
                cur_h = ah;
                set_size ((float) aw, (float) ah);
                canvas.set_size (aw, ah);
                redrawn = true;
            }
            if (!redrawn) {
                canvas.invalidate ();
            }
            queue_redraw ();
        }

        public void place_snapped (double stage_x, double stage_y, Mtk.Rectangle mon_geom, float scale) {
            int q = PantheonPlus.HiDpiUtils.alignment_quantum (scale > 0.0f ? scale : 1.0f);
            int rel_x = (int) Math.round (stage_x - (double) mon_geom.x);
            int rel_y = (int) Math.round (stage_y - (double) mon_geom.y);
            set_position (
                (float) (mon_geom.x + PantheonPlus.HiDpiUtils.snap_nearest (rel_x, q)),
                (float) (mon_geom.y + PantheonPlus.HiDpiUtils.snap_nearest (rel_y, q))
            );
        }

        public void redraw () {
            canvas.invalidate ();
            queue_redraw ();
        }
    }

    /**
     * Tactile elementary Blueberry circular resize handle (rendered once per scale).
     */
    public class HandleDotActor : SharpCanvasActor {
        public const int BOX_SIZE = 12;
        private bool highlighted = false;

        public HandleDotActor () {
            base ();
        }

        public void set_highlighted (bool h, float scale) {
            if (highlighted != h || cur_w == 0 || Math.fabsf (scale - cur_scale) > 0.001f) {
                highlighted = h;
                configure_geometry (BOX_SIZE, BOX_SIZE, scale);
            }
        }

        public void center_at (double cx, double cy, Mtk.Rectangle mon_geom, float scale) {
            if (cur_w == 0 || Math.fabsf (scale - cur_scale) > 0.001f) {
                configure_geometry (BOX_SIZE, BOX_SIZE, scale);
            }
            place_snapped (cx - (double) cur_w * 0.5, cy - (double) cur_h * 0.5, mon_geom, scale);
        }

        protected override void draw_content (Cairo.Context cr, int width, int height) {
            double cx = (double) width * 0.5;
            double cy = (double) height * 0.5;
            double r = highlighted ? 4.3 : 3.6;

            // Soft drop shadow
            cr.set_source_rgba (0.0, 0.0, 0.0, 0.35);
            cr.arc (cx, cy + 0.8, r + 0.9, 0.0, Math.PI * 2.0);
            cr.fill ();

            // Pure white body
            cr.set_source_rgb (1.0, 1.0, 1.0);
            cr.arc (cx, cy, r, 0.0, Math.PI * 2.0);
            cr.fill ();

            // Dynamic Pantheon accent 500/300 crisp ring
            if (highlighted) {
                var c = accent.rgb300 ();
                cr.set_source_rgb (c.r, c.g, c.b);
                cr.set_line_width (1.8);
            } else {
                var c = accent.rgb500 ();
                cr.set_source_rgb (c.r, c.g, c.b);
                cr.set_line_width (1.5);
            }
            cr.arc (cx, cy, r, 0.0, Math.PI * 2.0);
            cr.stroke ();
        }
    }

    /**
     * Floating dimension badge (e.g. "1280 × 720") anchored above top-left of selection.
     */
    public class DimBadgeActor : SharpCanvasActor {
        private string label_text = "";
        private int last_w = -1;
        private int last_h = -1;
        private Pango.FontDescription mono_font;

        public DimBadgeActor () {
            base ();
            string sans_fam, mono_fam;
            double text_scale;
            OverlayTypography.read_interface_fonts (out sans_fam, out mono_fam, out text_scale);
            mono_font = OverlayTypography.make_font (mono_fam, 9.5, text_scale, Pango.Weight.MEDIUM);
        }

        public void update_badge (int phys_w, int phys_h, double sel_x1, double sel_y1, Mtk.Rectangle mon_geom, float scale) {
            bool text_changed = (phys_w != last_w || phys_h != last_h);
            if (text_changed || cur_w == 0 || Math.fabsf (scale - cur_scale) > 0.001f) {
                last_w = phys_w;
                last_h = phys_h;
                label_text = "%d × %d".printf (phys_w, phys_h);

                // Measure text dynamically with Pango so 4K/8K coords & scaled fonts never clip
                int tw, th;
                OverlayTypography.measure_text (mono_font, label_text, out tw, out th);
                int est_w = int.max (64, tw + 18);
                int est_h = int.max (24, th + 10);
                configure_geometry (est_w, est_h, scale);
            }

            double gap = 8.0;
            double bx = sel_x1;
            double by = sel_y1 - (double) cur_h - gap;

            // Flip inside top-left if close to monitor top edge
            if (by < (double) mon_geom.y + 6.0) {
                by = sel_y1 + gap;
            }
            // Clamp cleanly inside monitor
            double max_x = (double) (mon_geom.x + mon_geom.width) - (double) cur_w - 6.0;
            double max_y = (double) (mon_geom.y + mon_geom.height) - (double) cur_h - 6.0;
            bx = bx.clamp ((double) mon_geom.x + 6.0, Math.fmax ((double) mon_geom.x + 6.0, max_x));
            by = by.clamp ((double) mon_geom.y + 6.0, Math.fmax ((double) mon_geom.y + 6.0, max_y));

            place_snapped (bx, by, mon_geom, scale);
            visible = true;
        }

        protected override void draw_content (Cairo.Context cr, int width, int height) {
            double pad = 1.0;
            double rw = (double) width - pad * 2.0;
            double rh = (double) height - pad * 2.0;

            // Frosted dark pill
            PantheonPlus.HiDpiUtils.rounded_rect (cr, pad, pad, rw, rh, 6.0);
            cr.set_source_rgba (0.09, 0.10, 0.12, 0.86);
            cr.fill_preserve ();
            cr.set_source_rgba (1.0, 1.0, 1.0, 0.16);
            cr.set_line_width (1.0);
            cr.stroke ();

            var layout = Pango.cairo_create_layout (cr);
            layout.set_font_description (mono_font);
            layout.set_single_paragraph_mode (true);
            layout.set_text (label_text, -1);

            int tw, th;
            layout.get_pixel_size (out tw, out th);
            double tx = Math.floor (((double) width - (double) tw) * 0.5);
            double ty = Math.floor (((double) height - (double) th) * 0.5);

            cr.set_source_rgba (0.98, 0.98, 0.99, 0.96);
            cr.move_to (tx, ty);
            Pango.cairo_show_layout (cr, layout);
        }
    }

    /**
     * Snipaste-grade 11x11 pixel cursor magnifier loupe with crosshair & live #RRGGBB readout.
     */
    public class LoupeActor : SharpCanvasActor {
        public const int RADIUS = 5;
        public const int GRID_SIDE = RADIUS * 2 + 1; // 11
        private const int CELL = 11;                 // 11x11 logical px per pixel -> 121x121 grid
        private const int PAD = 6;

        private uint8[]? patch_rgb = null;
        private uint8 center_r = 0;
        private uint8 center_g = 0;
        private uint8 center_b = 0;
        private int phys_x = 0;
        private int phys_y = 0;

        private Pango.FontDescription hex_font;
        private Pango.FontDescription sub_font;
        private bool zh_locale = false;
        private string sub_text = "";
        private int card_w = GRID_SIDE * CELL + PAD * 2;
        private int card_h = GRID_SIDE * CELL + PAD * 2 + 44;
        private int row1_h = 16;
        private double swatch_size = 14.0;

        public string current_hex {
            owned get {
                return "#%02X%02X%02X".printf (center_r, center_g, center_b);
            }
        }

        public LoupeActor () {
            base ();
            string sans_fam, mono_fam;
            double text_scale;
            OverlayTypography.read_interface_fonts (out sans_fam, out mono_fam, out text_scale);
            hex_font = OverlayTypography.make_font (mono_fam, 9.0, text_scale, Pango.Weight.MEDIUM);
            sub_font = OverlayTypography.make_font (sans_fam, 8.0, text_scale, Pango.Weight.NORMAL);
            zh_locale = OverlayTypography.is_zh_locale ();
        }

        public void update_at (double stage_x, double stage_y, double local_x, double local_y, CaptureManager capture, Mtk.Rectangle local_mon, float scale) {
            uint8[] rgb;
            uint8 cr_val, cg_val, cb_val;
            if (!capture.sample_loupe_patch (stage_x, stage_y, RADIUS, out rgb, out cr_val, out cg_val, out cb_val)) {
                visible = false;
                return;
            }

            uint8 dr, dg, db;
            int px, py;
            capture.sample_stage_pixel (stage_x, stage_y, out dr, out dg, out db, out px, out py);

            patch_rgb = (owned) rgb;
            center_r = cr_val;
            center_g = cg_val;
            center_b = cb_val;
            phys_x = px;
            phys_y = py;

            sub_text = zh_locale
                ? "%d,%d · C 复制".printf (phys_x, phys_y)
                : "%d,%d · C Copy".printf (phys_x, phys_y);

            int hex_w, hex_h, sub_w, sub_h;
            OverlayTypography.measure_text (hex_font, current_hex, out hex_w, out hex_h);
            OverlayTypography.measure_text (sub_font, sub_text, out sub_w, out sub_h);

            swatch_size = Math.fmax (14.0, Math.fmin (20.0, (double) hex_h));
            row1_h = int.max ((int) Math.ceil (swatch_size), hex_h);
            int row1_w = (int) Math.ceil (swatch_size + 5.0) + hex_w;
            int grid_px = GRID_SIDE * CELL;
            int inner_w = int.max (grid_px, int.max (row1_w, sub_w));
            int footer_h = 7 + row1_h + 4 + sub_h + 6;
            card_w = inner_w + PAD * 2;
            card_h = grid_px + PAD * 2 + footer_h;

            configure_geometry (card_w + 8, card_h + 8, scale);

            double offset = 22.0;
            double lx = local_x + offset;
            double ly = local_y + offset;

            if (lx + (double) card_w + 8.0 > (double) (local_mon.x + local_mon.width)) {
                lx = local_x - (double) card_w - offset;
            }
            if (ly + (double) card_h + 8.0 > (double) (local_mon.y + local_mon.height)) {
                ly = local_y - (double) card_h - offset;
            }

            lx = lx.clamp ((double) local_mon.x + 6.0, Math.fmax ((double) local_mon.x + 6.0, (double) (local_mon.x + local_mon.width) - (double) cur_w - 4.0));
            ly = ly.clamp ((double) local_mon.y + 6.0, Math.fmax ((double) local_mon.y + 6.0, (double) (local_mon.y + local_mon.height) - (double) cur_h - 4.0));

            place_snapped (lx, ly, local_mon, scale);
            visible = true;
        }

        protected override void draw_content (Cairo.Context cr, int width, int height) {
            if (patch_rgb == null) {
                return;
            }

            double ox = 4.0;
            double oy = 4.0;
            double cw = (double) card_w;
            double ch = (double) card_h;

            // Subtle elevation shadow
            PantheonPlus.HiDpiUtils.rounded_rect (cr, ox, oy + 2.0, cw, ch, 8.0);
            cr.set_source_rgba (0.0, 0.0, 0.0, 0.42);
            cr.fill ();

            // Dark frosted card
            PantheonPlus.HiDpiUtils.rounded_rect (cr, ox, oy, cw, ch, 8.0);
            cr.set_source_rgba (0.11, 0.12, 0.14, 0.94);
            cr.fill_preserve ();
            cr.set_source_rgba (1.0, 1.0, 1.0, 0.16);
            cr.set_line_width (1.0);
            cr.stroke ();

            // Pixel grid centered horizontally inside the card when footer text widens card
            double gs = (double) (GRID_SIDE * CELL);
            double gx = ox + Math.floor ((cw - gs) * 0.5);
            double gy = oy + (double) PAD;

            cr.save ();
            PantheonPlus.HiDpiUtils.rounded_rect (cr, gx, gy, gs, gs, 4.0);
            cr.clip ();

            int idx = 0;
            for (int row = 0; row < GRID_SIDE; row++) {
                for (int col = 0; col < GRID_SIDE; col++) {
                    double r = (double) patch_rgb[idx] / 255.0;
                    double g = (double) patch_rgb[idx + 1] / 255.0;
                    double b = (double) patch_rgb[idx + 2] / 255.0;
                    idx += 3;
                    cr.set_source_rgb (r, g, b);
                    cr.rectangle (gx + (double) (col * CELL), gy + (double) (row * CELL), (double) CELL, (double) CELL);
                    cr.fill ();
                }
            }

            // Subtle pixel grid lines
            cr.set_source_rgba (1.0, 1.0, 1.0, 0.10);
            cr.set_line_width (0.6);
            for (int i = 1; i < GRID_SIDE; i++) {
                double p = (double) (i * CELL) + 0.5;
                cr.move_to (gx + p, gy);
                cr.line_to (gx + p, gy + gs);
                cr.move_to (gx, gy + p);
                cr.line_to (gx + gs, gy + p);
            }
            cr.stroke ();

            // Center crosshair band (dynamic Pantheon accent translucent guide)
            double center_x = gx + (double) (RADIUS * CELL);
            double center_y = gy + (double) (RADIUS * CELL);
            var ac500 = accent.rgb500 ();

            cr.set_source_rgba (ac500.r, ac500.g, ac500.b, 0.30);
            cr.rectangle (center_x, gy, (double) CELL, (double) (RADIUS * CELL));
            cr.rectangle (center_x, center_y + (double) CELL, (double) CELL, (double) (RADIUS * CELL));
            cr.rectangle (gx, center_y, (double) (RADIUS * CELL), (double) CELL);
            cr.rectangle (center_x + (double) CELL, center_y, (double) (RADIUS * CELL), (double) CELL);
            cr.fill ();

            // Crisp center pixel highlight box (white inner + accent outer)
            cr.set_source_rgb (ac500.r, ac500.g, ac500.b);
            cr.set_line_width (2.0);
            cr.rectangle (center_x + 0.5, center_y + 0.5, (double) CELL - 1.0, (double) CELL - 1.0);
            cr.stroke ();
            cr.set_source_rgba (1.0, 1.0, 1.0, 0.95);
            cr.set_line_width (0.8);
            cr.rectangle (center_x + 1.6, center_y + 1.6, (double) CELL - 3.2, (double) CELL - 3.2);
            cr.stroke ();

            cr.restore ();

            // Grid outer hairline
            PantheonPlus.HiDpiUtils.rounded_rect (cr, gx, gy, gs, gs, 4.0);
            cr.set_source_rgba (1.0, 1.0, 1.0, 0.18);
            cr.set_line_width (1.0);
            cr.stroke ();

            // Footer: swatch + #RRGGBB + coords + hint
            double fx = ox + (double) PAD;
            double fy = gy + gs + 7.0;

            // Color swatch
            double swatch_y = fy + Math.floor (((double) row1_h - swatch_size) * 0.5);
            PantheonPlus.HiDpiUtils.rounded_rect (cr, fx, swatch_y, swatch_size, swatch_size, 3.0);
            cr.set_source_rgb ((double) center_r / 255.0, (double) center_g / 255.0, (double) center_b / 255.0);
            cr.fill_preserve ();
            cr.set_source_rgba (1.0, 1.0, 1.0, 0.35);
            cr.set_line_width (0.9);
            cr.stroke ();

            // Hex value
            var hex_layout = Pango.cairo_create_layout (cr);
            hex_layout.set_font_description (hex_font);
            hex_layout.set_single_paragraph_mode (true);
            hex_layout.set_text (current_hex, -1);
            int hex_tw, hex_th;
            hex_layout.get_pixel_size (out hex_tw, out hex_th);
            cr.set_source_rgba (0.98, 0.98, 0.99, 0.96);
            cr.move_to (fx + swatch_size + 5.0, fy + Math.floor (((double) row1_h - (double) hex_th) * 0.5));
            Pango.cairo_show_layout (cr, hex_layout);

            // Second line: coords + [C] copy hint
            var sub_layout = Pango.cairo_create_layout (cr);
            sub_layout.set_font_description (sub_font);
            sub_layout.set_single_paragraph_mode (true);
            sub_layout.set_text (sub_text, -1);
            cr.set_source_rgba (0.72, 0.74, 0.78, 0.88);
            cr.move_to (fx, fy + (double) row1_h + 4.0);
            Pango.cairo_show_layout (cr, sub_layout);
        }
    }

    /**
     * Elementary OS 8 floating action toolbar (Pin, Edit/Satty, Save, Cancel, Copy).
     */
    public class ToolbarActor : SharpCanvasActor {
        private const int SHADOW_PAD = 8;
        private const int ICON_BTN_W = 34;
        private const int BAR_PAD_X = 6;
        private const int GAP = 4;
        private const int SEP_W = 9;

        public bool dark_mode { get; set; default = true; }
        public ToolbarAction hovered_action { get; private set; default = ToolbarAction.NONE; }

        private BoxRect[] btn_rects = new BoxRect[5];
        private double bar_origin_x = 0.0;
        private double bar_origin_y = 0.0;

        private Pango.FontDescription copy_font;
        private Pango.FontDescription tip_font;
        private bool zh_locale = false;
        private string copy_label = "Copy";
        private int btn_h = 30;
        private int bar_h = 40;
        private int copy_btn_w = 72;
        private int bar_w = 241;
        private int tooltip_area_h = 26;
        private int total_canvas_w = 257;

        public ToolbarActor () {
            base ();
            string sans_fam, mono_fam;
            double text_scale;
            OverlayTypography.read_interface_fonts (out sans_fam, out mono_fam, out text_scale);
            copy_font = OverlayTypography.make_font (sans_fam, 9.5, text_scale, Pango.Weight.MEDIUM);
            tip_font = OverlayTypography.make_font (sans_fam, 8.5, text_scale, Pango.Weight.NORMAL);
            zh_locale = OverlayTypography.is_zh_locale ();
            copy_label = zh_locale ? "复制" : "Copy";
            compute_button_rects ();
        }

        private void compute_button_rects () {
            int copy_tw, copy_th;
            OverlayTypography.measure_text (copy_font, copy_label, out copy_tw, out copy_th);
            copy_btn_w = int.max (72, 28 + copy_tw + 12);
            btn_h = int.max (30, copy_th + 10);
            bar_h = btn_h + 10;

            int max_tip_w = 0;
            int max_tip_h = 0;
            ToolbarAction[] all_actions = {
                ToolbarAction.PIN,
                ToolbarAction.EDIT,
                ToolbarAction.SAVE,
                ToolbarAction.CANCEL,
                ToolbarAction.COPY
            };
            foreach (var act in all_actions) {
                int tw, th;
                OverlayTypography.measure_text (tip_font, tooltip_for (act), out tw, out th);
                if (tw > max_tip_w) max_tip_w = tw;
                if (th > max_tip_h) max_tip_h = th;
            }
            tooltip_area_h = int.max (26, max_tip_h + 13);

            bar_w = BAR_PAD_X * 2 + ICON_BTN_W * 4 + copy_btn_w + GAP * 4 + SEP_W;
            total_canvas_w = int.max (bar_w + SHADOW_PAD * 2, max_tip_w + 22);

            bar_origin_x = Math.floor (((double) total_canvas_w - (double) bar_w) * 0.5);
            bar_origin_y = (double) (SHADOW_PAD + tooltip_area_h);

            double x = bar_origin_x + (double) BAR_PAD_X;
            double by = bar_origin_y + ((double) bar_h - (double) btn_h) * 0.5;

            btn_rects[ToolbarAction.PIN] = { x, by, (double) ICON_BTN_W, (double) btn_h };
            x += ICON_BTN_W + GAP;

            btn_rects[ToolbarAction.EDIT] = { x, by, (double) ICON_BTN_W, (double) btn_h };
            x += ICON_BTN_W + GAP;

            btn_rects[ToolbarAction.SAVE] = { x, by, (double) ICON_BTN_W, (double) btn_h };
            x += ICON_BTN_W + GAP + SEP_W;

            btn_rects[ToolbarAction.CANCEL] = { x, by, (double) ICON_BTN_W, (double) btn_h };
            x += ICON_BTN_W + GAP;

            btn_rects[ToolbarAction.COPY] = { x, by, (double) copy_btn_w, (double) btn_h };
        }

        public void show_for_selection (double sel_x1, double sel_y1, double sel_x2, double sel_y2, Mtk.Rectangle mon_geom, float scale) {
            int total_w = total_canvas_w;
            int total_h = bar_h + SHADOW_PAD * 2 + tooltip_area_h;
            configure_geometry (total_w, total_h, scale);

            double gap = 10.0;
            // Align toolbar right edge with selection right edge (classic Snipaste)
            double bar_x = sel_x2 - (double) bar_w;
            double bar_y = sel_y2 + gap;

            // Flip above selection if near bottom of monitor
            if (bar_y + (double) bar_h + 8.0 > (double) (mon_geom.y + mon_geom.height)) {
                double above_y = sel_y1 - (double) bar_h - gap;
                if (above_y >= (double) mon_geom.y + 8.0) {
                    bar_y = above_y;
                } else {
                    // Selection spans full monitor height: anchor neatly inside bottom-right
                    bar_y = Math.fmin (sel_y2 - (double) bar_h - 12.0, (double) (mon_geom.y + mon_geom.height) - (double) bar_h - 12.0);
                }
            }

            double min_x = (double) mon_geom.x + 8.0;
            double max_x = Math.fmax (min_x, (double) (mon_geom.x + mon_geom.width) - (double) bar_w - 8.0);
            bar_x = bar_x.clamp (min_x, max_x);

            double min_y = (double) mon_geom.y + 8.0;
            double max_y = Math.fmax (min_y, (double) (mon_geom.y + mon_geom.height) - (double) bar_h - 8.0);
            bar_y = bar_y.clamp (min_y, max_y);

            // Offset by bar_origin_x/y so the visible card aligns exactly to (bar_x, bar_y)
            place_snapped (bar_x - bar_origin_x, bar_y - bar_origin_y, mon_geom, scale);
            visible = true;
        }

        public ToolbarAction hit_test_stage (double stage_x, double stage_y) {
            if (!visible) {
                return ToolbarAction.NONE;
            }
            double lx = stage_x - (double) this.x;
            double ly = stage_y - (double) this.y;

            for (int i = 0; i < btn_rects.length; i++) {
                if (btn_rects[i].contains (lx, ly)) {
                    return (ToolbarAction) i;
                }
            }
            return ToolbarAction.NONE;
        }

        public bool contains_stage_card (double stage_x, double stage_y) {
            if (!visible) {
                return false;
            }
            double lx = stage_x - (double) this.x;
            double ly = stage_y - (double) this.y;
            return lx >= bar_origin_x && lx <= bar_origin_x + (double) bar_w &&
                   ly >= bar_origin_y && ly <= bar_origin_y + (double) bar_h;
        }

        public bool update_hover_stage (double stage_x, double stage_y) {
            var next = hit_test_stage (stage_x, stage_y);
            if (next != hovered_action) {
                hovered_action = next;
                redraw ();
                return true;
            }
            return false;
        }

        public void clear_hover () {
            if (hovered_action != ToolbarAction.NONE) {
                hovered_action = ToolbarAction.NONE;
                redraw ();
            }
        }

        private string tooltip_for (ToolbarAction act) {
            if (zh_locale) {
                switch (act) {
                    case ToolbarAction.PIN:    return "贴图到屏幕 (F3)";
                    case ToolbarAction.EDIT:   return "在 Satty 中标注 (E)";
                    case ToolbarAction.SAVE:   return "保存截图 (Ctrl+S)";
                    case ToolbarAction.CANCEL: return "取消 (Esc)";
                    case ToolbarAction.COPY:   return "复制到剪贴板 (Enter)";
                    default:                   return "";
                }
            }
            switch (act) {
                case ToolbarAction.PIN:    return "Pin to Screen (F3)";
                case ToolbarAction.EDIT:   return "Annotate in Satty (E)";
                case ToolbarAction.SAVE:   return "Save Screenshot (Ctrl+S)";
                case ToolbarAction.CANCEL: return "Cancel (Esc)";
                case ToolbarAction.COPY:   return "Copy to Clipboard (Enter)";
                default:                   return "";
            }
        }

        protected override void draw_content (Cairo.Context cr, int width, int height) {
            double bx = bar_origin_x;
            double by = bar_origin_y;
            double bw = (double) bar_w;
            double bh = (double) bar_h;

            // Elevation shadow (2-layer elementary style)
            PantheonPlus.HiDpiUtils.rounded_rect (cr, bx, by + 3.0, bw, bh, 9.0);
            cr.set_source_rgba (0.0, 0.0, 0.0, dark_mode ? 0.44 : 0.18);
            cr.fill ();
            PantheonPlus.HiDpiUtils.rounded_rect (cr, bx, by + 1.0, bw, bh, 9.0);
            cr.set_source_rgba (0.0, 0.0, 0.0, dark_mode ? 0.28 : 0.10);
            cr.fill ();

            // Toolbar card fill
            PantheonPlus.HiDpiUtils.rounded_rect (cr, bx, by, bw, bh, 8.0);
            if (dark_mode) {
                cr.set_source_rgba (0.20, 0.20, 0.20, 0.97); // #333333
            } else {
                cr.set_source_rgba (0.98, 0.98, 0.98, 0.98); // #fafafa
            }
            cr.fill_preserve ();

            // Outer border
            if (dark_mode) {
                cr.set_source_rgba (0.0, 0.0, 0.0, 0.78);
            } else {
                cr.set_source_rgba (0.0, 0.0, 0.0, 0.20);
            }
            cr.set_line_width (1.0);
            cr.stroke ();

            // Subtle inner top bevel highlight
            PantheonPlus.HiDpiUtils.rounded_rect (cr, bx + 1.0, by + 1.0, bw - 2.0, bh - 2.0, 7.0);
            cr.set_source_rgba (1.0, 1.0, 1.0, dark_mode ? 0.10 : 0.75);
            cr.set_line_width (1.0);
            cr.stroke ();

            // Vertical separator between Save and Cancel
            double sep_x = Math.floor (btn_rects[ToolbarAction.SAVE].x + btn_rects[ToolbarAction.SAVE].w + (double) GAP + (double) SEP_W * 0.5) + 0.5;
            cr.set_source_rgba (0.0, 0.0, 0.0, dark_mode ? 0.45 : 0.14);
            cr.set_line_width (1.0);
            cr.move_to (sep_x, by + 9.0);
            cr.line_to (sep_x, by + bh - 9.0);
            cr.stroke ();

            cr.set_source_rgba (1.0, 1.0, 1.0, dark_mode ? 0.08 : 0.70);
            cr.move_to (sep_x + 1.0, by + 9.0);
            cr.line_to (sep_x + 1.0, by + bh - 9.0);
            cr.stroke ();

            // Icon buttons
            draw_icon_button (cr, ToolbarAction.PIN);
            draw_icon_button (cr, ToolbarAction.EDIT);
            draw_icon_button (cr, ToolbarAction.SAVE);
            draw_icon_button (cr, ToolbarAction.CANCEL);
            draw_copy_button (cr);

            // Floating crisp tooltip pill above hovered button
            if (hovered_action != ToolbarAction.NONE) {
                draw_tooltip (cr, hovered_action, (double) width);
            }
        }

        private void draw_icon_button (Cairo.Context cr, ToolbarAction act) {
            BoxRect r = btn_rects[act];
            bool hovered = (hovered_action == act);

            if (hovered) {
                PantheonPlus.HiDpiUtils.rounded_rect (cr, r.x, r.y, r.w, r.h, 6.0);
                if (act == ToolbarAction.CANCEL) {
                    cr.set_source_rgba (0.929, 0.325, 0.325, dark_mode ? 0.24 : 0.15);
                } else {
                    cr.set_source_rgba (dark_mode ? 1.0 : 0.0, dark_mode ? 1.0 : 0.0, dark_mode ? 1.0 : 0.0, dark_mode ? 0.11 : 0.07);
                }
                cr.fill ();
            }

            double cx = r.x + r.w * 0.5;
            double cy = r.y + r.h * 0.5;

            if (act == ToolbarAction.CANCEL) {
                if (dark_mode) {
                    cr.set_source_rgba (1.0, 0.55, 0.51, hovered ? 1.0 : 0.90); // #ff8c82
                } else {
                    cr.set_source_rgba (0.776, 0.149, 0.180, hovered ? 1.0 : 0.88); // #c6262e
                }
            } else {
                if (dark_mode) {
                    cr.set_source_rgba (0.97, 0.97, 0.98, hovered ? 1.0 : 0.88);
                } else {
                    cr.set_source_rgba (0.18, 0.19, 0.21, hovered ? 1.0 : 0.85);
                }
            }

            cr.set_line_cap (Cairo.LineCap.ROUND);
            cr.set_line_join (Cairo.LineJoin.ROUND);
            cr.set_line_width (1.6);

            switch (act) {
                case ToolbarAction.PIN:
                    // Clean tilted pushpin
                    cr.save ();
                    cr.translate (cx, cy);
                    cr.rotate (Math.PI * 0.25);
                    cr.move_to (-3.5, -5.5);
                    cr.line_to (3.5, -5.5);
                    cr.move_to (-2.3, -5.5);
                    cr.line_to (-2.3, -0.5);
                    cr.line_to (-4.5, 1.6);
                    cr.line_to (4.5, 1.6);
                    cr.line_to (2.3, -0.5);
                    cr.line_to (2.3, -5.5);
                    cr.move_to (0.0, 1.6);
                    cr.line_to (0.0, 6.5);
                    cr.stroke ();
                    cr.restore ();
                    break;

                case ToolbarAction.EDIT:
                    // Clean pencil
                    cr.save ();
                    cr.translate (cx, cy);
                    cr.move_to (-5.5, 5.5);
                    cr.line_to (-4.3, 1.5);
                    cr.line_to (2.8, -5.6);
                    cr.line_to (5.6, -2.8);
                    cr.line_to (-1.5, 4.3);
                    cr.close_path ();
                    cr.stroke ();
                    cr.move_to (1.1, -3.9);
                    cr.line_to (3.9, -1.1);
                    cr.stroke ();
                    cr.restore ();
                    break;

                case ToolbarAction.SAVE:
                    // Clean download / save tray
                    cr.save ();
                    cr.translate (cx, cy);
                    cr.move_to (0.0, -6.0);
                    cr.line_to (0.0, 2.2);
                    cr.move_to (-3.4, -0.8);
                    cr.line_to (0.0, 2.6);
                    cr.line_to (3.4, -0.8);
                    cr.move_to (-5.5, 2.8);
                    cr.line_to (-5.5, 5.5);
                    cr.line_to (5.5, 5.5);
                    cr.line_to (5.5, 2.8);
                    cr.stroke ();
                    cr.restore ();
                    break;

                case ToolbarAction.CANCEL:
                    cr.move_to (cx - 4.5, cy - 4.5);
                    cr.line_to (cx + 4.5, cy + 4.5);
                    cr.move_to (cx + 4.5, cy - 4.5);
                    cr.line_to (cx - 4.5, cy + 4.5);
                    cr.stroke ();
                    break;

                default:
                    break;
            }
        }

        private void draw_copy_button (Cairo.Context cr) {
            BoxRect r = btn_rects[ToolbarAction.COPY];
            bool hovered = (hovered_action == ToolbarAction.COPY);

            // Dynamic Pantheon suggested-action button
            var ac300 = accent.rgb300 ();
            var ac500 = accent.rgb500 ();
            var ac700 = accent.rgb700 ();
            var fg = accent.pill_fg ();
            PantheonPlus.HiDpiUtils.rounded_rect (cr, r.x, r.y, r.w, r.h, 6.0);
            var grad = new Cairo.Pattern.linear (r.x, r.y, r.x, r.y + r.h);
            if (hovered) {
                var h_top = PantheonPlus.AccentRgb.mix (ac500, ac300, 0.42);
                var h_bot = PantheonPlus.AccentRgb.mix (ac500, ac700, 0.14);
                grad.add_color_stop_rgb (0.0, h_top.r, h_top.g, h_top.b);
                grad.add_color_stop_rgb (1.0, h_bot.r, h_bot.g, h_bot.b);
            } else {
                var b_bot = PantheonPlus.AccentRgb.mix (ac500, ac700, 0.30);
                grad.add_color_stop_rgb (0.0, ac500.r, ac500.g, ac500.b);
                grad.add_color_stop_rgb (1.0, b_bot.r, b_bot.g, b_bot.b);
            }
            cr.set_source (grad);
            cr.fill_preserve ();

            cr.set_source_rgba (ac700.r, ac700.g, ac700.b, dark_mode ? 0.85 : 0.90);
            cr.set_line_width (1.0);
            cr.stroke ();

            // Subtle top inner gloss
            PantheonPlus.HiDpiUtils.rounded_rect (cr, r.x + 1.0, r.y + 1.0, r.w - 2.0, r.h - 2.0, 5.0);
            cr.set_source_rgba (1.0, 1.0, 1.0, 0.22);
            cr.set_line_width (0.9);
            cr.stroke ();

            // Checkmark icon + localized Copy label
            double cy = r.y + r.h * 0.5;
            cr.set_source_rgb (fg.r, fg.g, fg.b);
            cr.set_line_cap (Cairo.LineCap.ROUND);
            cr.set_line_join (Cairo.LineJoin.ROUND);
            cr.set_line_width (1.8);
            cr.move_to (r.x + 12.0, cy + 0.3);
            cr.line_to (r.x + 15.6, cy + 3.9);
            cr.line_to (r.x + 22.0, cy - 3.6);
            cr.stroke ();

            var layout = Pango.cairo_create_layout (cr);
            layout.set_font_description (copy_font);
            layout.set_single_paragraph_mode (true);
            layout.set_text (copy_label, -1);
            int tw, th;
            layout.get_pixel_size (out tw, out th);
            cr.move_to (r.x + 28.0, Math.floor (r.y + (r.h - (double) th) * 0.5));
            Pango.cairo_show_layout (cr, layout);
        }

        private void draw_tooltip (Cairo.Context cr, ToolbarAction act, double total_w) {
            string text = tooltip_for (act);
            if (text.length == 0) {
                return;
            }

            var layout = Pango.cairo_create_layout (cr);
            layout.set_font_description (tip_font);
            layout.set_single_paragraph_mode (true);
            layout.set_text (text, -1);
            int tw, th;
            layout.get_pixel_size (out tw, out th);

            double pw = (double) tw + 14.0;
            double ph = (double) th + 7.0;
            BoxRect br = btn_rects[act];
            double px = (br.x + br.w * 0.5 - pw * 0.5).clamp (2.0, Math.fmax (2.0, total_w - pw - 2.0));
            double py = bar_origin_y - ph - 5.0;

            PantheonPlus.HiDpiUtils.rounded_rect (cr, px, py, pw, ph, 5.0);
            cr.set_source_rgba (0.09, 0.10, 0.12, 0.90);
            cr.fill_preserve ();
            cr.set_source_rgba (1.0, 1.0, 1.0, 0.15);
            cr.set_line_width (0.8);
            cr.stroke ();

            cr.set_source_rgba (0.98, 0.98, 0.99, 0.96);
            cr.move_to (Math.floor (px + 7.0), Math.floor (py + 3.5));
            Pango.cairo_show_layout (cr, layout);
        }
    }

    /**
     * Subtle 160ms 4-edge Slate/Blueberry inward vignette pulse over the captured selection
     * (matching user preference against full-screen blinding white flash).
     */
    public class VignettePulseActor : SharpCanvasActor {
        private double progress = 0.0;
        private uint timer_id = 0;
        private int64 start_us = 0;
        private const double DURATION_MS = 160.0;

        public signal void finished ();

        public VignettePulseActor () {
            base ();
        }

        public void play (double x1, double y1, double x2, double y2, Mtk.Rectangle mon_geom, float scale) {
            stop ();
            int w = int.max (4, (int) Math.ceil (x2 - x1));
            int h = int.max (4, (int) Math.ceil (y2 - y1));

            // Cap vignette texture scale if selection is huge (>2200px) so 160ms animation stays 120fps
            float eff_scale = scale;
            if ((double) w * (double) eff_scale > 2200.0 || (double) h * (double) eff_scale > 2200.0) {
                eff_scale = 1.0f;
            }

            progress = 0.0;
            configure_geometry (w, h, eff_scale);
            set_position ((float) Math.floor (x1), (float) Math.floor (y1));
            visible = true;

            start_us = GLib.get_monotonic_time ();
            timer_id = GLib.Timeout.add (12, () => {
                double elapsed_ms = (double) (GLib.get_monotonic_time () - start_us) / 1000.0;
                progress = (elapsed_ms / DURATION_MS).clamp (0.0, 1.0);
                redraw ();
                if (elapsed_ms >= DURATION_MS) {
                    timer_id = 0;
                    visible = false;
                    finished ();
                    return Source.REMOVE;
                }
                return Source.CONTINUE;
            });
        }

        public void stop () {
            if (timer_id != 0) {
                Source.remove (timer_id);
                timer_id = 0;
            }
            visible = false;
        }

        protected override void draw_content (Cairo.Context cr, int width, int height) {
            double t = progress.clamp (0.0, 1.0);
            double ease = 1.0 - Math.pow (1.0 - t, 3.0);
            double fade = Math.pow (1.0 - t, 1.4);

            double rw = (double) width;
            double rh = (double) height;
            double inset = Math.fmin (14.0, Math.fmin (rw, rh) * 0.08) * ease;
            double ix1 = inset;
            double iy1 = inset;
            double irw = Math.fmax (2.0, rw - inset * 2.0);
            double irh = Math.fmax (2.0, rh - inset * 2.0);
            double ix2 = ix1 + irw;
            double iy2 = iy1 + irh;
            double band = Math.fmax (8.0, Math.fmin (32.0, Math.fmin (irw, irh) * 0.22) * (1.0 - 0.35 * ease));

            double dark_a = 0.34 * fade;
            double light_a = 0.26 * fade;

            cr.save ();
            cr.rectangle (ix1, iy1, irw, irh);
            cr.clip ();

            var ac300 = accent.rgb300 ();
            var ac500 = accent.rgb500 ();

            // Top
            var pt = new Cairo.Pattern.linear (0.0, iy1, 0.0, iy1 + band);
            pt.add_color_stop_rgba (0.0, 0.055, 0.078, 0.122, dark_a);
            pt.add_color_stop_rgba (0.32, ac300.r, ac300.g, ac300.b, light_a);
            pt.add_color_stop_rgba (1.0, 0.0, 0.0, 0.0, 0.0);
            cr.set_source (pt);
            cr.rectangle (ix1, iy1, irw, band);
            cr.fill ();

            // Bottom
            var pb = new Cairo.Pattern.linear (0.0, iy2, 0.0, iy2 - band);
            pb.add_color_stop_rgba (0.0, 0.055, 0.078, 0.122, dark_a);
            pb.add_color_stop_rgba (0.32, ac300.r, ac300.g, ac300.b, light_a);
            pb.add_color_stop_rgba (1.0, 0.0, 0.0, 0.0, 0.0);
            cr.set_source (pb);
            cr.rectangle (ix1, iy2 - band, irw, band);
            cr.fill ();

            // Left
            var pl = new Cairo.Pattern.linear (ix1, 0.0, ix1 + band, 0.0);
            pl.add_color_stop_rgba (0.0, 0.055, 0.078, 0.122, dark_a);
            pl.add_color_stop_rgba (0.32, ac300.r, ac300.g, ac300.b, light_a);
            pl.add_color_stop_rgba (1.0, 0.0, 0.0, 0.0, 0.0);
            cr.set_source (pl);
            cr.rectangle (ix1, iy1, band, irh);
            cr.fill ();

            // Right
            var pr = new Cairo.Pattern.linear (ix2, 0.0, ix2 - band, 0.0);
            pr.add_color_stop_rgba (0.0, 0.055, 0.078, 0.122, dark_a);
            pr.add_color_stop_rgba (0.32, ac300.r, ac300.g, ac300.b, light_a);
            pr.add_color_stop_rgba (1.0, 0.0, 0.0, 0.0, 0.0);
            cr.set_source (pr);
            cr.rectangle (ix2 - band, iy1, band, irh);
            cr.fill ();

            // Subtle accent inner hairline
            cr.set_source_rgba (ac500.r, ac500.g, ac500.b, 0.75 * fade);
            cr.set_line_width (1.5);
            cr.rectangle (ix1 + 0.75, iy1 + 0.75, Math.fmax (0.0, irw - 1.5), Math.fmax (0.0, irh - 1.5));
            cr.stroke ();

            cr.restore ();
        }
    }
}
