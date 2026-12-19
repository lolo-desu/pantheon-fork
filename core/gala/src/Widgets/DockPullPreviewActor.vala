/*
 * Copyright 2026 pantheon-plus contributors
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Minimalist Dock-matched dark/light frosted glass pull-preview rectangle
 * with GPU 9-slice chrome & elevation shadow, live BackgroundBlurEffect,
 * and a 52px app icon that protrudes from the bottom center while floating
 * and transitions to the exact center when magnetically snapped to any of
 * the 7 screen edge/corner tiling zones.
 */

namespace Gala {
    public enum DockPullSnapZone {
        NONE,
        MAXIMIZE,
        LEFT,
        RIGHT,
        TOP_LEFT,
        TOP_RIGHT,
        BOTTOM_LEFT,
        BOTTOM_RIGHT
    }

    public class DockPullPreviewActor : Clutter.Actor {
        private const int ICON_SIZE_LOGICAL = 52;
        private const int ICON_OVERLAP_LOGICAL = 32;
        private const double CORNER_RADIUS_LOGICAL = 12.0;
        private const int CARD_SHADOW_PAD_LOGICAL = 32;
        private const int ICON_SHADOW_PAD_LOGICAL = 22;

        private const int CHROME_TEX_W_LOGICAL = 128;
        private const int CHROME_TEX_H_LOGICAL = 160;
        private const int CHROME_SLICE_X_LOGICAL = 20;
        private const int CHROME_SLICE_Y_LOGICAL = 24;

        private const int SHADOW_TEX_W_LOGICAL = 160;
        private const int SHADOW_TEX_H_LOGICAL = 176;
        private const int SHADOW_SLICE_X_LOGICAL = 60;
        private const int SHADOW_SLICE_TOP_LOGICAL = 64;
        private const int SHADOW_SLICE_BOTTOM_LOGICAL = 56;

        private const uint BLOOM_SCALE_DURATION_MS = 320;
        private const uint BLOOM_OPACITY_DURATION_MS = 110;
        private const uint SNAP_MORPH_DURATION_MS = 220;
        private const uint UNSNAP_MORPH_DURATION_MS = 200;
        private const uint CANCEL_COLLAPSE_DURATION_MS = 200;
        private const uint MORPH_FADE_DURATION_MS = 160;
        public const uint SNAP_FADE_DURATION_MS = 180;
        private const double MIN_BLOOM_SCALE = 0.24;
        private const double CANCEL_HINT_SCALE = 0.90;

        /**
         * Zero-churn 9-slice Clutter.Content backed by a tiny Cairo-rendered
         * Cogl.Texture2D. Redraws only on theme or scale change so resizing
         * across 2560x1440+ monitors during 144Hz snap morphs allocates zero
         * per-frame Cairo bitmaps while preserving razor-sharp 1px borders,
         * specular bevels, and exact circular 12px rounded corners.
         */
        private class NineSliceContent : GLib.Object, Clutter.Content {
            public int tex_width { get; construct; }
            public int tex_height { get; construct; }
            public float slice_left { get; construct; }
            public float slice_right { get; construct; }
            public float slice_top { get; construct; }
            public float slice_bottom { get; construct; }
            public bool skip_center { get; construct; }

            private float scale_factor = 1.0f;
            private unowned Clutter.Actor? attached_actor = null;
            private Cogl.Context? cogl_context = null;
            private Cogl.Pipeline? pipeline = null;
            private Cogl.Texture? texture = null;
            private bool dirty = true;

            public signal void draw (Cairo.Context ctx, int width, int height);

            public NineSliceContent (
                int tex_width,
                int tex_height,
                float slice_left,
                float slice_right,
                float slice_top,
                float slice_bottom,
                bool skip_center = false
            ) {
                Object (
                    tex_width: tex_width,
                    tex_height: tex_height,
                    slice_left: slice_left,
                    slice_right: slice_right,
                    slice_top: slice_top,
                    slice_bottom: slice_bottom,
                    skip_center: skip_center
                );
            }

            public override void attached (Clutter.Actor actor) {
                attached_actor = actor;
#if HAS_MUTTER47
                cogl_context = actor.context.get_backend ().get_cogl_context ();
#else
                cogl_context = Clutter.get_default_backend ().get_cogl_context ();
#endif
                pipeline = new Cogl.Pipeline (cogl_context);
                pipeline.set_layer_null_texture (0);
                pipeline.set_layer_filters (0, Cogl.PipelineFilter.LINEAR, Cogl.PipelineFilter.LINEAR);
                pipeline.set_layer_wrap_mode (0, Cogl.PipelineWrapMode.CLAMP_TO_EDGE);

                float rscale = actor.get_resource_scale ();
                if (rscale > 0.0f) {
                    scale_factor = rscale;
                }
                dirty = true;
            }

            public override void detached (Clutter.Actor actor) {
                if (attached_actor == actor) {
                    attached_actor = null;
                }
                cogl_context = null;
                pipeline = null;
                texture = null;
                dirty = true;
            }

            public void set_scale_factor (float new_scale) {
                if (new_scale > 0.0f && Math.fabsf (new_scale - scale_factor) > 0.001f) {
                    scale_factor = new_scale;
                    invalidate ();
                }
            }

            public void invalidate () {
                dirty = true;
                texture = null;
                if (attached_actor != null) {
                    attached_actor.queue_redraw ();
                }
            }

            public void invalidate_size () { }

            public bool get_preferred_size (out float out_width, out float out_height) {
                out_width = (float) tex_width;
                out_height = (float) tex_height;
                return tex_width > 0 && tex_height > 0;
            }

            private void rebuild_texture () {
                if (cogl_context == null || pipeline == null || tex_width <= 0 || tex_height <= 0) {
                    return;
                }

                int real_w = int.max (1, (int) Math.ceilf ((float) tex_width * scale_factor));
                int real_h = int.max (1, (int) Math.ceilf ((float) tex_height * scale_factor));

#if HAS_MUTTER51
                var bitmap = new Cogl.Bitmap.with_size (cogl_context, real_w, real_h, Cogl.PixelFormat.ARGB32_NATIVE);
#else
                var bitmap = new Cogl.Bitmap.with_size (cogl_context, real_w, real_h, Cogl.PixelFormat.CAIRO_ARGB32_COMPAT);
#endif
                unowned Cogl.Buffer? buffer = bitmap.get_buffer ();
                if (buffer == null) {
                    return;
                }

                buffer.set_update_hint (Cogl.BufferUpdateHint.STATIC);
                void* data = buffer.map (Cogl.BufferAccess.READ_WRITE, Cogl.BufferMapHint.DISCARD);
                Cairo.ImageSurface surface;
                bool mapped;
                if (data != null) {
                    surface = new Cairo.ImageSurface.for_data (
                        (uchar[]) data,
                        Cairo.Format.ARGB32,
                        real_w,
                        real_h,
                        bitmap.get_rowstride ()
                    );
                    mapped = true;
                } else {
                    surface = new Cairo.ImageSurface (Cairo.Format.ARGB32, real_w, real_h);
                    mapped = false;
                }

                surface.set_device_scale (scale_factor, scale_factor);
                var cr = new Cairo.Context (surface);
                draw (cr, tex_width, tex_height);
                surface.flush ();

                if (mapped) {
                    buffer.unmap ();
                } else {
                    int size = surface.get_stride () * real_h;
                    buffer.set_data (0, surface.get_data (), size);
                }

                texture = new Cogl.Texture2D.from_bitmap (bitmap);
                pipeline.set_layer_texture (0, texture);
                dirty = false;
            }

            public void paint_content (Clutter.Actor actor, Clutter.PaintNode root, Clutter.PaintContext paint_context) {
                if (pipeline == null || cogl_context == null) {
                    return;
                }

                if (dirty || texture == null) {
                    rebuild_texture ();
                }
                if (texture == null) {
                    return;
                }

                float w = actor.width;
                float h = actor.height;
                if (w <= 0.5f || h <= 0.5f) {
                    return;
                }

                uint8 paint_op = actor.get_paint_opacity ();
                if (paint_op == 0) {
                    return;
                }

                float op_f = (float) paint_op / 255.0f;
                var alpha = Cogl.Color.from_4f (1.0f, 1.0f, 1.0f, op_f);
                alpha.premultiply ();
                pipeline.set_color (alpha);

                float sl = float.min (slice_left, w * 0.5f);
                float sr = float.min (slice_right, w * 0.5f);
                float st = float.min (slice_top, h * 0.5f);
                float sb = float.min (slice_bottom, h * 0.5f);

                float u_l = (sl / (float) tex_width).clamp (0.0f, 0.5f);
                float u_r = (1.0f - sr / (float) tex_width).clamp (0.5f, 1.0f);
                float v_t = (st / (float) tex_height).clamp (0.0f, 0.5f);
                float v_b = (1.0f - sb / (float) tex_height).clamp (0.5f, 1.0f);

                float[] xs = { 0.0f, sl, w - sr, w };
                float[] ys = { 0.0f, st, h - sb, h };
                float[] us = { 0.0f, u_l, u_r, 1.0f };
                float[] vs = { 0.0f, v_t, v_b, 1.0f };

                var node = new Clutter.PipelineNode (pipeline);
                for (int row = 0; row < 3; row++) {
                    float y1 = ys[row];
                    float y2 = ys[row + 1];
                    if (y2 - y1 <= 0.01f) {
                        continue;
                    }
                    for (int col = 0; col < 3; col++) {
                        if (skip_center && row == 1 && col == 1) {
                            continue;
                        }
                        float x1 = xs[col];
                        float x2 = xs[col + 1];
                        if (x2 - x1 <= 0.01f) {
                            continue;
                        }
                        Clutter.ActorBox rect = { x1, y1, x2, y2 };
                        node.add_texture_rectangle (rect, us[col], vs[row], us[col + 1], vs[row + 1]);
                    }
                }
                root.add_child (node);
            }
        }

        private class NineSliceActor : Clutter.Actor {
            protected NineSliceContent slice_content;

            protected void init_slice_content (
                int tex_w,
                int tex_h,
                float slice_l,
                float slice_r,
                float slice_t,
                float slice_b,
                bool skip_center = false
            ) {
                slice_content = new NineSliceContent (
                    tex_w,
                    tex_h,
                    slice_l,
                    slice_r,
                    slice_t,
                    slice_b,
                    skip_center
                );
                slice_content.draw.connect ((ctx, w, h) => {
                    draw_slice (ctx, w, h);
                });
                content = slice_content;
            }

            public override void allocate (Clutter.ActorBox box) {
                base.allocate (box);
                if (slice_content != null) {
                    slice_content.set_scale_factor (get_resource_scale ());
                }
            }

            public override void resource_scale_changed () {
                base.resource_scale_changed ();
                if (slice_content != null) {
                    slice_content.set_scale_factor (get_resource_scale ());
                }
            }

            public void redraw () {
                if (slice_content != null) {
                    slice_content.invalidate ();
                }
            }

            protected virtual void draw_slice (Cairo.Context ctx, int width, int height) { }
        }

        private class CardShadowCanvas : NineSliceActor {
            public int pad { get; construct; }
            public float ui_scale { get; construct; }

            public CardShadowCanvas (int pad, float ui_scale) {
                Object (pad: pad, ui_scale: ui_scale);
                int tex_w = Utils.scale_to_int (SHADOW_TEX_W_LOGICAL, ui_scale);
                int tex_h = Utils.scale_to_int (SHADOW_TEX_H_LOGICAL, ui_scale);
                float sx = (float) Utils.scale_to_int (SHADOW_SLICE_X_LOGICAL, ui_scale);
                float st = (float) Utils.scale_to_int (SHADOW_SLICE_TOP_LOGICAL, ui_scale);
                float sb = (float) Utils.scale_to_int (SHADOW_SLICE_BOTTOM_LOGICAL, ui_scale);
                init_slice_content (tex_w, tex_h, sx, sx, st, sb, true);
            }

            protected override void draw_slice (Cairo.Context ctx, int width, int height) {
                ctx.save ();
                ctx.set_operator (Cairo.Operator.CLEAR);
                ctx.paint ();
                ctx.restore ();

                int card_w = width - pad * 2;
                int card_h = height - pad * 2;
                if (card_w <= 0 || card_h <= 0) {
                    return;
                }

                var is_dark = Drawing.StyleManager.get_instance ().prefers_color_scheme == Drawing.StyleManager.ColorScheme.DARK;
                double radius = CORNER_RADIUS_LOGICAL * ui_scale;
                double base_alpha = is_dark ? 0.44 : 0.24;

                // Soft multi-layer ambient + elevation drop shadow around the card
                ctx.save ();
                ctx.set_operator (Cairo.Operator.OVER);
                const int LAYERS = 8;
                for (int i = LAYERS; i >= 1; i--) {
                    double t = (double) i / (double) LAYERS;
                    double spread = t * 18.0 * ui_scale;
                    double y_off = (3.5 + t * 10.5) * ui_scale;
                    double falloff = (1.0 - t) * (1.0 - t);
                    double layer_alpha = base_alpha * (0.045 + 0.145 * falloff);

                    Drawing.Utilities.cairo_rounded_rectangle (
                        ctx,
                        pad - spread * 0.65,
                        pad + y_off - spread * 0.45,
                        card_w + spread * 1.30,
                        card_h + spread * 1.10,
                        radius + spread * 0.55
                    );
                    ctx.set_source_rgba (0.0, 0.0, 0.0, layer_alpha);
                    ctx.fill ();
                }

                // Punch out the exact frosted card interior so BackgroundBlurEffect
                // never samples shadow pixels behind the translucent glass.
                ctx.set_operator (Cairo.Operator.CLEAR);
                Drawing.Utilities.cairo_rounded_rectangle (
                    ctx,
                    pad,
                    pad,
                    card_w,
                    card_h,
                    radius
                );
                ctx.fill ();
                ctx.restore ();
            }
        }

        private class CardChromeCanvas : NineSliceActor {
            public float ui_scale { get; construct; }

            public CardChromeCanvas (float ui_scale) {
                Object (ui_scale: ui_scale);
                int tex_w = Utils.scale_to_int (CHROME_TEX_W_LOGICAL, ui_scale);
                int tex_h = Utils.scale_to_int (CHROME_TEX_H_LOGICAL, ui_scale);
                float sx = (float) Utils.scale_to_int (CHROME_SLICE_X_LOGICAL, ui_scale);
                float sy = (float) Utils.scale_to_int (CHROME_SLICE_Y_LOGICAL, ui_scale);
                init_slice_content (tex_w, tex_h, sx, sx, sy, sy, false);
            }

            protected override void draw_slice (Cairo.Context ctx, int width, int height) {
                ctx.save ();
                ctx.set_operator (Cairo.Operator.CLEAR);
                ctx.paint ();
                ctx.restore ();

                if (width <= 0 || height <= 0) {
                    return;
                }

                var is_dark = Drawing.StyleManager.get_instance ().prefers_color_scheme == Drawing.StyleManager.ColorScheme.DARK;
                double stroke = double.max (1.0, (double) Utils.scale_to_int (1, ui_scale));
                double half_stroke = stroke * 0.5;
                double outer_r = CORNER_RADIUS_LOGICAL * ui_scale;
                double card_r = double.max (1.0, outer_r - half_stroke);

                // 1. Clean Dock-matched frosted glass fill (no titlebar, no header strip, no text)
                ctx.save ();
                ctx.set_operator (Cairo.Operator.SOURCE);
                Drawing.Utilities.cairo_rounded_rectangle (
                    ctx,
                    half_stroke,
                    half_stroke,
                    width - stroke,
                    height - stroke,
                    card_r
                );

                var glass_fill = new Cairo.Pattern.linear (0.0, half_stroke, 0.0, height - half_stroke);
                if (is_dark) {
                    glass_fill.add_color_stop_rgba (0.0, 42.0 / 255.0, 44.0 / 255.0, 49.0 / 255.0, 0.59);
                    glass_fill.add_color_stop_rgba (0.5, 36.0 / 255.0, 38.0 / 255.0, 42.0 / 255.0, 0.58);
                    glass_fill.add_color_stop_rgba (1.0, 30.0 / 255.0, 32.0 / 255.0, 36.0 / 255.0, 0.61);
                } else {
                    glass_fill.add_color_stop_rgba (0.0, 250.0 / 255.0, 250.0 / 255.0, 252.0 / 255.0, 0.68);
                    glass_fill.add_color_stop_rgba (0.5, 246.0 / 255.0, 246.0 / 255.0, 246.0 / 255.0, 0.64);
                    glass_fill.add_color_stop_rgba (1.0, 238.0 / 255.0, 240.0 / 255.0, 244.0 / 255.0, 0.62);
                }
                ctx.set_source (glass_fill);
                ctx.fill ();

                // 2. 4-edge specular inset bevel (top 0.36, sides 0.09, bottom 0.22 in dark mode)
                ctx.set_operator (Cairo.Operator.OVER);
                double inset = stroke * 1.5;
                double inner_r = double.max (1.0, outer_r - inset);
                if (width > inset * 2.0 && height > inset * 2.0) {
                    Drawing.Utilities.cairo_rounded_rectangle (
                        ctx,
                        inset,
                        inset,
                        width - inset * 2.0,
                        height - inset * 2.0,
                        inner_r
                    );

                    var bevel = new Cairo.Pattern.linear (0.0, inset, 0.0, height - inset);
                    if (is_dark) {
                        bevel.add_color_stop_rgba (0.0, 1.0, 1.0, 1.0, 0.36);
                        bevel.add_color_stop_rgba (0.14, 1.0, 1.0, 1.0, 0.09);
                        bevel.add_color_stop_rgba (0.86, 1.0, 1.0, 1.0, 0.09);
                        bevel.add_color_stop_rgba (1.0, 1.0, 1.0, 1.0, 0.22);
                    } else {
                        bevel.add_color_stop_rgba (0.0, 1.0, 1.0, 1.0, 0.78);
                        bevel.add_color_stop_rgba (0.14, 1.0, 1.0, 1.0, 0.28);
                        bevel.add_color_stop_rgba (0.86, 1.0, 1.0, 1.0, 0.28);
                        bevel.add_color_stop_rgba (1.0, 1.0, 1.0, 1.0, 0.42);
                    }
                    ctx.set_line_width (stroke);
                    ctx.set_source (bevel);
                    ctx.stroke ();
                }

                // 3. Crisp 1px outer border
                Drawing.Utilities.cairo_rounded_rectangle (
                    ctx,
                    half_stroke,
                    half_stroke,
                    width - stroke,
                    height - stroke,
                    card_r
                );
                ctx.set_line_width (stroke);
                if (is_dark) {
                    ctx.set_source_rgba (0.0, 0.0, 0.0, 0.72);
                } else {
                    ctx.set_source_rgba (0.0, 0.0, 0.0, 0.22);
                }
                ctx.stroke ();
                ctx.restore ();
            }
        }

        private class IconShadowCanvas : CanvasActor {
            public int icon_px { get; construct; }
            public int pad { get; construct; }
            public float ui_scale { get; construct; }

            public IconShadowCanvas (int icon_px, int pad, float ui_scale) {
                Object (icon_px: icon_px, pad: pad, ui_scale: ui_scale);
            }

            protected override void draw (Cairo.Context ctx, int width, int height) {
                ctx.save ();
                ctx.set_operator (Cairo.Operator.CLEAR);
                ctx.paint ();
                ctx.restore ();

                if (width <= 0 || height <= 0) {
                    return;
                }

                var is_dark = Drawing.StyleManager.get_instance ().prefers_color_scheme == Drawing.StyleManager.ColorScheme.DARK;
                double cx = pad + icon_px * 0.5;
                double cy = pad + icon_px * 0.5;
                double base_r = icon_px * 0.42;

                ctx.save ();
                ctx.set_operator (Cairo.Operator.OVER);

                // Soft diffused ambient shadow directly beneath the 52px icon
                double ambient_y = cy + 6.0 * ui_scale;
                double ambient_outer = base_r + 14.0 * ui_scale;
                var ambient = new Cairo.Pattern.radial (cx, ambient_y, base_r * 0.18, cx, ambient_y, ambient_outer);
                double peak_ambient = is_dark ? 0.50 : 0.34;
                ambient.add_color_stop_rgba (0.0, 0.0, 0.0, 0.0, peak_ambient);
                ambient.add_color_stop_rgba (0.48, 0.0, 0.0, 0.0, peak_ambient * 0.52);
                ambient.add_color_stop_rgba (0.80, 0.0, 0.0, 0.0, peak_ambient * 0.14);
                ambient.add_color_stop_rgba (1.0, 0.0, 0.0, 0.0, 0.0);
                ctx.set_source (ambient);
                ctx.paint ();

                // Tighter grounded contact shadow around icon base
                double contact_y = cy + 3.0 * ui_scale;
                double contact_outer = base_r + 6.0 * ui_scale;
                var contact = new Cairo.Pattern.radial (cx, contact_y, base_r * 0.15, cx, contact_y, contact_outer);
                double peak_contact = is_dark ? 0.34 : 0.22;
                contact.add_color_stop_rgba (0.0, 0.0, 0.0, 0.0, peak_contact);
                contact.add_color_stop_rgba (0.65, 0.0, 0.0, 0.0, peak_contact * 0.36);
                contact.add_color_stop_rgba (1.0, 0.0, 0.0, 0.0, 0.0);
                ctx.set_source (contact);
                ctx.paint ();

                ctx.restore ();
            }
        }

        public int card_width { get; private set; }
        public int card_height { get; private set; }
        public float ui_scale { get; private set; default = 1.0f; }
        public DockPullSnapZone current_snap_zone { get; private set; default = DockPullSnapZone.NONE; }

        private int icon_px;
        private int overlap_px;
        private int card_shadow_pad;
        private int icon_shadow_pad;

        private float cur_x = 0.0f;
        private float cur_y = 0.0f;
        private float cur_w = 0.0f;
        private float cur_h = 0.0f;
        private float cur_icon_t = 0.0f; // 0.0 = floating protruding bottom, 1.0 = snapped exact center

        private float last_cursor_x = 0.0f;
        private float last_cursor_y = 0.0f;

        private Mtk.Rectangle current_snap_preview_rect = {};
        private Clutter.Timeline? morph_timeline = null;
        private float morph_from_x = 0.0f;
        private float morph_from_y = 0.0f;
        private float morph_from_w = 0.0f;
        private float morph_from_h = 0.0f;
        private float morph_from_icon_t = 0.0f;
        private float morph_to_x = 0.0f;
        private float morph_to_y = 0.0f;
        private float morph_to_w = 0.0f;
        private float morph_to_h = 0.0f;
        private float morph_to_icon_t = 0.0f;

        private CardShadowCanvas card_shadow_actor;
        private Clutter.Actor blur_actor;
        private BackgroundBlurEffect blur_effect;
        private CardChromeCanvas card_chrome_actor;
        private IconShadowCanvas icon_shadow_actor;
        private Gala.Icon icon_actor;

        private ulong style_scheme_handler_id = 0;
        private bool bloom_done = false;
        private bool in_cancel_hint = false;
        private bool dismissing = false;
        private bool destroyed_flag = false;

        public DockPullPreviewActor (
            string app_id,
            Meta.Window? target_window,
            Mtk.Rectangle monitor_geom,
            float ui_scale
        ) {
            Object ();

            this.ui_scale = ui_scale > 0.0f ? ui_scale : 1.0f;

            double mon_logical_w = (double) monitor_geom.width / (double) this.ui_scale;
            double card_w_logical = (mon_logical_w * 0.17).clamp (280.0, 380.0);
            double card_h_logical = Math.round (card_w_logical * 0.62);

            card_width = Utils.scale_to_int ((int) Math.round (card_w_logical), this.ui_scale);
            card_height = Utils.scale_to_int ((int) Math.round (card_h_logical), this.ui_scale);

            icon_px = Utils.scale_to_int (ICON_SIZE_LOGICAL, this.ui_scale);
            overlap_px = Utils.scale_to_int (ICON_OVERLAP_LOGICAL, this.ui_scale);
            card_shadow_pad = Utils.scale_to_int (CARD_SHADOW_PAD_LOGICAL, this.ui_scale);
            icon_shadow_pad = Utils.scale_to_int (ICON_SHADOW_PAD_LOGICAL, this.ui_scale);

            reactive = false;
            clip_to_allocation = false;
            set_pivot_point (0.5f, 0.5f);

            // 1. Soft elevation shadow behind card (9-slice, interior punched out for clean blur)
            card_shadow_actor = new CardShadowCanvas (card_shadow_pad, this.ui_scale) {
                reactive = false
            };
            card_shadow_actor.set_pivot_point (0.5f, 0.5f);
            add_child (card_shadow_actor);

            // 2. Real Dock-matched Gaussian blur strictly sized to the frosted rectangle
            blur_actor = new Clutter.Actor () {
                reactive = false
            };
            blur_actor.set_pivot_point (0.5f, 0.5f);
            blur_effect = new BackgroundBlurEffect (12, (float) CORNER_RADIUS_LOGICAL, this.ui_scale);
            blur_actor.add_effect (blur_effect);
            add_child (blur_actor);

            // 3. Clean frosted glass card chrome (9-slice: tint, 4-edge bevel, 1px border — zero titlebar/text)
            card_chrome_actor = new CardChromeCanvas (this.ui_scale) {
                reactive = false
            };
            card_chrome_actor.set_pivot_point (0.5f, 0.5f);
            add_child (card_chrome_actor);

            // 4. Soft drop shadow underneath 52px app icon
            icon_shadow_actor = new IconShadowCanvas (icon_px, icon_shadow_pad, this.ui_scale) {
                reactive = false
            };
            icon_shadow_actor.set_size (icon_px + icon_shadow_pad * 2, icon_px + icon_shadow_pad * 2);
            add_child (icon_shadow_actor);

            // 5. 52px app icon (bottom-protruding when floating, exact-centered when snapped)
            var resolved_icon = resolve_app_icon (app_id, target_window);
            icon_actor = new Gala.Icon (ICON_SIZE_LOGICAL, this.ui_scale) {
                reactive = false
            };
            icon_actor.gicon = resolved_icon;
            if (icon_actor.content == null) {
                icon_actor.gicon = new GLib.ThemedIcon ("application-x-executable");
            }
            add_child (icon_actor);

            apply_preview_geometry (0.0f, 0.0f, (float) card_width, (float) card_height, 0.0f);

            // Sync blur_actor opacity with container unless collapsed into standalone icon
            notify["opacity"].connect (() => {
                if (blur_actor != null && !in_cancel_hint) {
                    blur_actor.opacity = opacity;
                    blur_actor.visible = opacity > 0U;
                }
            });

            unowned var style_manager = Drawing.StyleManager.get_instance ();
            style_scheme_handler_id = style_manager.notify["prefers-color-scheme"].connect (() => {
                card_shadow_actor.redraw ();
                card_chrome_actor.redraw ();
                icon_shadow_actor.content.invalidate ();
            });
        }

        public override bool has_overlaps () {
            // Prevent Clutter from redirecting this actor into an offscreen FBO during
            // opacity fades so BackgroundBlurEffect always samples the live stage framebuffer.
            return false;
        }

        private void stop_morph_timeline () {
            if (morph_timeline != null) {
                morph_timeline.stop ();
                morph_timeline = null;
            }
        }

        public override void destroy () {
            destroyed_flag = true;
            stop_morph_timeline ();

            if (style_scheme_handler_id != 0) {
                unowned var style_manager = Drawing.StyleManager.get_instance ();
                if (SignalHandler.is_connected (style_manager, style_scheme_handler_id)) {
                    SignalHandler.disconnect (style_manager, style_scheme_handler_id);
                }
                style_scheme_handler_id = 0;
            }

            base.destroy ();
        }

        private static GLib.Icon resolve_app_icon (string app_id, Meta.Window? target_window) {
            if (app_id != "") {
                unowned var app_system = Gala.AppSystem.get_default ();
                unowned var app = app_system.lookup_app (app_id);
                if (app == null && !app_id.ascii_down ().has_suffix (".desktop")) {
                    app = app_system.lookup_app (app_id + ".desktop");
                }

                if (app != null && app.icon != null) {
                    return app.icon;
                }

                var desktop_id = app_id.ascii_down ().has_suffix (".desktop") ? app_id : app_id + ".desktop";
                var desktop_info = new GLib.DesktopAppInfo (desktop_id);
                if (desktop_info != null) {
                    var desktop_icon = desktop_info.get_icon ();
                    if (desktop_icon != null) {
                        return desktop_icon;
                    }
                }
            }

            if (target_window != null) {
                var win_icon = Utils.get_icon_for_window (target_window);
                if (win_icon != null) {
                    return win_icon;
                }
            }

            return new GLib.ThemedIcon ("application-x-executable");
        }

        private void compute_floating_origin (float cursor_x, float cursor_y, out float fx, out float fy) {
            // Center the preview card and its centered app icon directly under the cursor
            fx = Math.roundf (cursor_x - (float) card_width * 0.5f);
            fy = Math.roundf (cursor_y - (float) card_height * 0.5f);
        }

        private void apply_preview_geometry (float px, float py, float pw, float ph, float icon_t) {
            cur_x = px;
            cur_y = py;
            cur_w = float.max (64.0f, pw);
            cur_h = float.max (48.0f, ph);
            cur_icon_t = icon_t.clamp (0.0f, 1.0f);

            float rx = Math.roundf (cur_x);
            float ry = Math.roundf (cur_y);
            float rw = Math.roundf (cur_w);
            float rh = Math.roundf (cur_h);

            x = rx;
            y = ry;
            set_size (rw, rh);

            card_shadow_actor.set_position (-card_shadow_pad, -card_shadow_pad);
            card_shadow_actor.set_size (rw + card_shadow_pad * 2, rh + card_shadow_pad * 2);

            blur_actor.set_position (0.0f, 0.0f);
            blur_actor.set_size (rw, rh);

            card_chrome_actor.set_position (0.0f, 0.0f);
            card_chrome_actor.set_size (rw, rh);

            float icon_x = Math.roundf ((rw - (float) icon_px) * 0.5f);
            float icon_y = Math.roundf ((rh - (float) icon_px) * 0.5f);

            icon_shadow_actor.set_position (icon_x - icon_shadow_pad, icon_y - icon_shadow_pad);
            icon_actor.set_position (icon_x, icon_y);
        }

        private void start_geometry_morph (
            float target_x,
            float target_y,
            float target_w,
            float target_h,
            float target_icon_t,
            uint duration_ms
        ) {
            stop_morph_timeline ();

            if (!Meta.Prefs.get_gnome_animations () || duration_ms == 0) {
                apply_preview_geometry (target_x, target_y, target_w, target_h, target_icon_t);
                return;
            }

            morph_from_x = cur_x;
            morph_from_y = cur_y;
            morph_from_w = cur_w;
            morph_from_h = cur_h;
            morph_from_icon_t = cur_icon_t;

            morph_to_x = target_x;
            morph_to_y = target_y;
            morph_to_w = target_w;
            morph_to_h = target_h;
            morph_to_icon_t = target_icon_t;

            var tl = new Clutter.Timeline.for_actor (this, duration_ms) {
                progress_mode = Clutter.AnimationMode.EASE_OUT_EXPO
            };
            morph_timeline = tl;

            tl.new_frame.connect (() => {
                if (destroyed_flag || morph_timeline != tl) {
                    return;
                }
                float p = (float) tl.get_progress ();
                apply_preview_geometry (
                    morph_from_x + (morph_to_x - morph_from_x) * p,
                    morph_from_y + (morph_to_y - morph_from_y) * p,
                    morph_from_w + (morph_to_w - morph_from_w) * p,
                    morph_from_h + (morph_to_h - morph_from_h) * p,
                    morph_from_icon_t + (morph_to_icon_t - morph_from_icon_t) * p
                );
            });

            tl.completed.connect (() => {
                if (morph_timeline != tl) {
                    return;
                }
                morph_timeline = null;
                if (!destroyed_flag) {
                    apply_preview_geometry (
                        morph_to_x,
                        morph_to_y,
                        morph_to_w,
                        morph_to_h,
                        morph_to_icon_t
                    );
                }
            });

            tl.start ();
        }

        public void update_cursor_position (float cursor_x, float cursor_y) {
            if (dismissing || destroyed_flag) {
                return;
            }

            last_cursor_x = cursor_x;
            last_cursor_y = cursor_y;

            if (current_snap_zone == DockPullSnapZone.NONE) {
                float fx, fy;
                compute_floating_origin (cursor_x, cursor_y, out fx, out fy);
                if (morph_timeline != null) {
                    // Continuously retarget floating destination while unsnapping so card tracks cursor with zero jump
                    morph_to_x = fx;
                    morph_to_y = fy;
                } else {
                    apply_preview_geometry (fx, fy, (float) card_width, (float) card_height, 0.0f);
                }
            }
        }

        public void morph_to_rect (DockPullSnapZone zone, Mtk.Rectangle preview_rect) {
            if (dismissing || destroyed_flag || zone == DockPullSnapZone.NONE) {
                return;
            }

            if (current_snap_zone == zone &&
                current_snap_preview_rect.x == preview_rect.x &&
                current_snap_preview_rect.y == preview_rect.y &&
                current_snap_preview_rect.width == preview_rect.width &&
                current_snap_preview_rect.height == preview_rect.height
            ) {
                return;
            }

            current_snap_zone = zone;
            current_snap_preview_rect = preview_rect;

            start_geometry_morph (
                (float) preview_rect.x,
                (float) preview_rect.y,
                (float) preview_rect.width,
                (float) preview_rect.height,
                1.0f,
                SNAP_MORPH_DURATION_MS
            );
        }

        public void morph_to_floating () {
            if (dismissing || destroyed_flag || current_snap_zone == DockPullSnapZone.NONE) {
                return;
            }

            current_snap_zone = DockPullSnapZone.NONE;
            current_snap_preview_rect = {};

            float fx, fy;
            compute_floating_origin (last_cursor_x, last_cursor_y, out fx, out fy);

            start_geometry_morph (
                fx,
                fy,
                (float) card_width,
                (float) card_height,
                0.0f,
                UNSNAP_MORPH_DURATION_MS
            );
        }

        public Mtk.Rectangle get_card_rect () {
            // Compute the current on-screen bounding box of the frosted rectangle accounting
            // for any in-progress bloom or cancel-hint scale around pivot_point.
            float px, py;
            get_pivot_point (out px, out py);

            double sx = scale_x > 0.01 ? scale_x : 1.0;
            double sy = scale_y > 0.01 ? scale_y : 1.0;

            double anchor_x = (double) cur_x + (double) cur_w * (double) px;
            double anchor_y = (double) cur_y + (double) cur_h * (double) py;

            double vis_x = anchor_x + (0.0 - (double) cur_w * (double) px) * sx;
            double vis_y = anchor_y + (0.0 - (double) cur_h * (double) py) * sy;
            double vis_w = (double) cur_w * sx;
            double vis_h = (double) cur_h * sy;

            return {
                (int) Math.round (vis_x),
                (int) Math.round (vis_y),
                int.max (48, (int) Math.round (vis_w)),
                int.max (32, (int) Math.round (vis_h))
            };
        }

        public void play_bloom () {
            dismissing = false;
            bloom_done = false;
            in_cancel_hint = false;

            remove_all_transitions ();
            set_pivot_point (0.5f, 0.5f);

            if (!Meta.Prefs.get_gnome_animations ()) {
                set_scale (1.0, 1.0);
                opacity = 255U;
                bloom_done = true;
                return;
            }

            set_scale (MIN_BLOOM_SCALE, MIN_BLOOM_SCALE);
            opacity = 0U;

            var scale_group = new Clutter.TransitionGroup () {
                duration = BLOOM_SCALE_DURATION_MS,
                remove_on_complete = true
            };

            var sx_trans = new Clutter.PropertyTransition ("scale-x") {
                duration = BLOOM_SCALE_DURATION_MS,
                progress_mode = Clutter.AnimationMode.EASE_OUT_EXPO,
                interval = new Clutter.Interval.with_values (typeof (double), MIN_BLOOM_SCALE, 1.0)
            };
            var sy_trans = new Clutter.PropertyTransition ("scale-y") {
                duration = BLOOM_SCALE_DURATION_MS,
                progress_mode = Clutter.AnimationMode.EASE_OUT_EXPO,
                interval = new Clutter.Interval.with_values (typeof (double), MIN_BLOOM_SCALE, 1.0)
            };
            scale_group.add_transition (sx_trans);
            scale_group.add_transition (sy_trans);
            scale_group.stopped.connect ((is_finished) => {
                if (is_finished && !dismissing) {
                    bloom_done = true;
                    if (in_cancel_hint) {
                        apply_cancel_hint_visuals (true);
                    }
                }
            });
            add_transition ("dock-pull-bloom-scale", scale_group);

            var op_trans = new Clutter.PropertyTransition ("opacity") {
                duration = BLOOM_OPACITY_DURATION_MS,
                progress_mode = Clutter.AnimationMode.EASE_OUT_QUAD,
                remove_on_complete = true,
                interval = new Clutter.Interval.with_values (typeof (uint), 0U, 255U)
            };
            add_transition ("dock-pull-bloom-opacity", op_trans);
        }

        public void set_cancel_zone_hint (bool in_cancel_zone) {
            if (dismissing || in_cancel_hint == in_cancel_zone) {
                return;
            }

            in_cancel_hint = in_cancel_zone;
            if (!bloom_done) {
                return;
            }

            apply_cancel_hint_visuals (in_cancel_zone);
        }

        private void animate_card_layer_collapse (Clutter.Actor layer, bool collapsed, uint duration_ms) {
            uint target_op = collapsed ? 0U : 255U;
            double target_sc = collapsed ? 0.28 : 1.0;
            layer.remove_transition ("dock-pull-icon-morph");

            if (!Meta.Prefs.get_gnome_animations () || duration_ms == 0) {
                layer.set_scale (target_sc, target_sc);
                layer.opacity = target_op;
                layer.visible = !collapsed;
                return;
            }

            if (!collapsed) {
                layer.visible = true;
            }

            var mode = collapsed ? Clutter.AnimationMode.EASE_OUT_CUBIC : Clutter.AnimationMode.EASE_OUT_EXPO;
            var group = new Clutter.TransitionGroup () {
                duration = duration_ms,
                remove_on_complete = true
            };
            group.add_transition (new Clutter.PropertyTransition ("opacity") {
                duration = duration_ms,
                progress_mode = mode,
                interval = new Clutter.Interval.with_values (typeof (uint), (uint) layer.opacity, target_op)
            });
            group.add_transition (new Clutter.PropertyTransition ("scale-x") {
                duration = duration_ms,
                progress_mode = mode,
                interval = new Clutter.Interval.with_values (typeof (double), layer.scale_x, target_sc)
            });
            group.add_transition (new Clutter.PropertyTransition ("scale-y") {
                duration = duration_ms,
                progress_mode = mode,
                interval = new Clutter.Interval.with_values (typeof (double), layer.scale_y, target_sc)
            });
            group.stopped.connect ((is_finished) => {
                if (is_finished && collapsed && !destroyed_flag) {
                    layer.visible = false;
                }
            });
            layer.add_transition ("dock-pull-icon-morph", group);
        }

        private void apply_cancel_hint_visuals (bool collapsed_to_icon) {
            uint dur = collapsed_to_icon ? 140U : 180U;
            animate_card_layer_collapse (card_shadow_actor, collapsed_to_icon, dur);
            animate_card_layer_collapse (blur_actor, collapsed_to_icon, dur);
            animate_card_layer_collapse (card_chrome_actor, collapsed_to_icon, dur);
        }

        public void play_cancel_collapse_to (float target_center_x, float target_center_y) {
            if (dismissing || destroyed_flag) {
                return;
            }
            dismissing = true;

            stop_morph_timeline ();
            remove_all_transitions ();
            if (!Meta.Prefs.get_gnome_animations ()) {
                finish_destroy ();
                return;
            }

            // Ensure card chrome/blur collapse into icon while gliding smoothly back to the Dock slot
            animate_card_layer_collapse (card_shadow_actor, true, 90U);
            animate_card_layer_collapse (blur_actor, true, 90U);
            animate_card_layer_collapse (card_chrome_actor, true, 90U);

            float dest_x = Math.roundf (target_center_x - cur_w * 0.5f);
            float dest_y = Math.roundf (target_center_y - cur_h * 0.5f);

            var group = new Clutter.TransitionGroup () {
                duration = CANCEL_COLLAPSE_DURATION_MS,
                remove_on_complete = true
            };
            group.add_transition (new Clutter.PropertyTransition ("x") {
                duration = CANCEL_COLLAPSE_DURATION_MS,
                progress_mode = Clutter.AnimationMode.EASE_OUT_CUBIC,
                interval = new Clutter.Interval.with_values (typeof (float), x, dest_x)
            });
            group.add_transition (new Clutter.PropertyTransition ("y") {
                duration = CANCEL_COLLAPSE_DURATION_MS,
                progress_mode = Clutter.AnimationMode.EASE_OUT_CUBIC,
                interval = new Clutter.Interval.with_values (typeof (float), y, dest_y)
            });
            group.add_transition (new Clutter.PropertyTransition ("opacity") {
                duration = CANCEL_COLLAPSE_DURATION_MS,
                progress_mode = Clutter.AnimationMode.EASE_OUT_QUAD,
                interval = new Clutter.Interval.with_values (typeof (uint), (uint) opacity, 0U)
            });
            group.stopped.connect (() => {
                finish_destroy ();
            });
            add_transition ("dock-pull-cancel-collapse", group);
        }

        private void finish_destroy () {
            if (destroyed_flag) {
                return;
            }

            unowned var parent = get_parent ();
            if (parent != null) {
                parent.remove_child (this);
            }
            destroy ();
        }

        public void play_cancel_collapse () {
            if (dismissing || destroyed_flag) {
                return;
            }
            dismissing = true;

            stop_morph_timeline ();
            remove_all_transitions ();
            if (!Meta.Prefs.get_gnome_animations ()) {
                finish_destroy ();
                return;
            }

            var group = new Clutter.TransitionGroup () {
                duration = CANCEL_COLLAPSE_DURATION_MS,
                remove_on_complete = true
            };
            group.add_transition (new Clutter.PropertyTransition ("scale-x") {
                duration = CANCEL_COLLAPSE_DURATION_MS,
                progress_mode = Clutter.AnimationMode.EASE_IN_CUBIC,
                interval = new Clutter.Interval.with_values (typeof (double), scale_x, MIN_BLOOM_SCALE)
            });
            group.add_transition (new Clutter.PropertyTransition ("scale-y") {
                duration = CANCEL_COLLAPSE_DURATION_MS,
                progress_mode = Clutter.AnimationMode.EASE_IN_CUBIC,
                interval = new Clutter.Interval.with_values (typeof (double), scale_y, MIN_BLOOM_SCALE)
            });
            group.add_transition (new Clutter.PropertyTransition ("opacity") {
                duration = CANCEL_COLLAPSE_DURATION_MS,
                progress_mode = Clutter.AnimationMode.EASE_IN_CUBIC,
                interval = new Clutter.Interval.with_values (typeof (uint), (uint) opacity, 0U)
            });
            group.stopped.connect (() => {
                finish_destroy ();
            });
            add_transition ("dock-pull-cancel-collapse", group);
        }

        public void play_morph_fade_out () {
            if (dismissing || destroyed_flag) {
                return;
            }
            dismissing = true;

            stop_morph_timeline ();
            remove_all_transitions ();
            if (!Meta.Prefs.get_gnome_animations ()) {
                finish_destroy ();
                return;
            }

            double target_sx = double.max (scale_x * 1.12, 1.08);
            double target_sy = double.max (scale_y * 1.12, 1.08);

            var group = new Clutter.TransitionGroup () {
                duration = MORPH_FADE_DURATION_MS,
                remove_on_complete = true
            };
            group.add_transition (new Clutter.PropertyTransition ("scale-x") {
                duration = MORPH_FADE_DURATION_MS,
                progress_mode = Clutter.AnimationMode.EASE_OUT_QUAD,
                interval = new Clutter.Interval.with_values (typeof (double), scale_x, target_sx)
            });
            group.add_transition (new Clutter.PropertyTransition ("scale-y") {
                duration = MORPH_FADE_DURATION_MS,
                progress_mode = Clutter.AnimationMode.EASE_OUT_QUAD,
                interval = new Clutter.Interval.with_values (typeof (double), scale_y, target_sy)
            });
            group.add_transition (new Clutter.PropertyTransition ("opacity") {
                duration = MORPH_FADE_DURATION_MS,
                progress_mode = Clutter.AnimationMode.EASE_OUT_QUAD,
                interval = new Clutter.Interval.with_values (typeof (uint), (uint) opacity, 0U)
            });
            group.stopped.connect (() => {
                finish_destroy ();
            });
            add_transition ("dock-pull-morph-fade", group);
        }

        public void play_snap_fade_out (uint duration_ms = SNAP_FADE_DURATION_MS) {
            if (dismissing || destroyed_flag) {
                return;
            }
            dismissing = true;

            stop_morph_timeline ();
            remove_all_transitions ();
            if (!Meta.Prefs.get_gnome_animations () || duration_ms == 0) {
                finish_destroy ();
                return;
            }

            var op_trans = new Clutter.PropertyTransition ("opacity") {
                duration = duration_ms,
                progress_mode = Clutter.AnimationMode.EASE_OUT_QUAD,
                remove_on_complete = true,
                interval = new Clutter.Interval.with_values (typeof (uint), (uint) opacity, 0U)
            };
            op_trans.stopped.connect (() => {
                finish_destroy ();
            });
            add_transition ("dock-pull-snap-fade", op_trans);
        }
    }
}
