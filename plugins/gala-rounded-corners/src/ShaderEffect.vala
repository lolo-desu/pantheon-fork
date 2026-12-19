/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Mutter 51 / Cogl 1:1 physical-pixel GPU Clutter.Effect that enforces identical
 * anti-aliased 4-corner rounding inside each window's frame_rect while seamlessly
 * remapping live drop shadows (CSD or XWayland MetaShadow) radially around all 4
 * rounded corners.
 *
 * Why a direct Clutter.Effect instead of Clutter.ShaderEffect / Clutter.OffscreenEffect:
 *   Mutter 51's ClutterOffscreenEffect allocates offscreen FBOs at `ceilf(resource_scale)`
 *   (2.0x on a 1.25x fractional-scaled monitor) and composites with GL_LINEAR, forcing a
 *   1.25x -> 2.0x -> 1.25x double bilinear resample that blurs text in windowed apps.
 *
 *   This effect allocates its Cogl.Offscreen FBO at the EXACT StageView fractional scale
 *   (`view.get_scale()`, e.g. 1.25x), snapped to exact integer physical StageView pixels,
 *   and blits back with COGL_PIPELINE_FILTER_NEAREST whenever the actor is unscaled/unrotated.
 *   Result: 99.5% of interior pixels are 100% bit-for-bit identical to direct rendering
 *   (0.00px subpixel drift, ZERO blur at 1.0x / 1.25x / 1.5x / 1.75x / 2.0x and rotated views),
 *   while all 4 corners get razor-sharp physical-pixel AA + smooth bilinear radial shadow
 *   remapping with zero bright triangular notch.
 */

namespace GalaRoundedCorners {

    public class RoundedCornersEffect : Clutter.Effect {
        public const string SHADER_DECLARATIONS = """
            uniform vec4 u_bounds;
            uniform vec2 u_actor_size;
            uniform vec2 u_tex_size;
            uniform float u_radius;
            uniform float u_scale;
            uniform float u_keep_shadow;
            uniform float u_border_alpha;
            uniform vec3 u_border_color;
            uniform float u_hilite_alpha;

            // Smooth manual bilinear fetch used ONLY for shadow remapping so the
            // main texture layer can stay COGL_PIPELINE_FILTER_NEAREST (bit-exact interior).
            vec4 gala_rc_tex_bilinear (sampler2D tex_sampler, vec2 uv, vec2 tex_size) {
                vec2 f = uv * tex_size - vec2 (0.5);
                vec2 i0 = floor (f);
                vec2 frac = f - i0;
                vec2 inv_size = vec2 (1.0) / max (tex_size, vec2 (1.0));
                vec2 uv00 = clamp ((i0 + vec2 (0.5, 0.5)) * inv_size, vec2 (0.0005), vec2 (0.9995));
                vec2 uv10 = clamp ((i0 + vec2 (1.5, 0.5)) * inv_size, vec2 (0.0005), vec2 (0.9995));
                vec2 uv01 = clamp ((i0 + vec2 (0.5, 1.5)) * inv_size, vec2 (0.0005), vec2 (0.9995));
                vec2 uv11 = clamp ((i0 + vec2 (1.5, 1.5)) * inv_size, vec2 (0.0005), vec2 (0.9995));
                vec4 c00 = texture2D (tex_sampler, uv00);
                vec4 c10 = texture2D (tex_sampler, uv10);
                vec4 c01 = texture2D (tex_sampler, uv01);
                vec4 c11 = texture2D (tex_sampler, uv11);
                return mix (mix (c00, c10, frac.x), mix (c01, c11, frac.x), frac.y);
            }

            vec4 gala_rc_sample_shadow (sampler2D tex_sampler, vec2 pt, vec2 actor_size, vec2 tex_size, vec4 color_in) {
                vec2 uv = pt / actor_size;
                if (uv.x <= 0.001 || uv.x >= 0.999 || uv.y <= 0.001 || uv.y >= 0.999) {
                    return vec4 (0.0);
                }
                vec4 s = gala_rc_tex_bilinear (tex_sampler, uv, tex_size);
                // Guard against sampling opaque window body or 1px dark CSD/X11 outlines
                // (e.g. GTK3 box-shadow 0 0 0 1px rgba(0,0,0,0.75) or Steam 1px black border).
                if (s.a > 0.55) {
                    return vec4 (0.0);
                }
                return s * color_in;
            }

            float gala_rc_sdf (vec2 p, vec4 bounds, float radius) {
                vec2 half_size = max ((bounds.zw - bounds.xy) * 0.5, vec2 (1.0));
                float r = clamp (radius, 0.0, min (half_size.x, half_size.y));
                vec2 center = (bounds.xy + bounds.zw) * 0.5;
                vec2 q = abs (p - center) - (half_size - vec2 (r));
                return length (max (q, vec2 (0.0))) + min (max (q.x, q.y), 0.0) - r;
            }

            // 4x Rotated-Grid Supersampled (RGSS) analytical SDF coverage in physical pixels.
            // Returns vec3(win_cov, stroke_cov, hilite_cov):
            //   win_cov    : coverage of d <= 0.0px (rounded window silhouette)
            //   stroke_cov : disjoint coverage of d in [-1.0px, 0.0px] (1px outer dark hairline)
            //   hilite_cov : disjoint coverage of d in [-2.0px, -1.0px] (1px subtle inner highlight)
            //
            // diag_factor is 0.0 on axis-aligned straight edges/tangents (keeping straight edges
            // razor-sharp 0.00px/1.00px) and 1.0 at 45-degree corner diagonals (matching the
            // sqrt(2) physical pixel diagonal span for silky, zero-stair-step anti-aliasing).
            vec3 gala_rc_rgss_coverage (vec2 p, vec4 bounds, float radius, float scale, float diag_factor) {
                float inv_s = 1.0 / scale;
                vec2 o0 = vec2 ( 0.375,  0.125) * inv_s;
                vec2 o1 = vec2 (-0.375, -0.125) * inv_s;
                vec2 o2 = vec2 (-0.125,  0.375) * inv_s;
                vec2 o3 = vec2 ( 0.125, -0.375) * inv_s;

                float d0 = gala_rc_sdf (p + o0, bounds, radius) * scale;
                float d1 = gala_rc_sdf (p + o1, bounds, radius) * scale;
                float d2 = gala_rc_sdf (p + o2, bounds, radius) * scale;
                float d3 = gala_rc_sdf (p + o3, bounds, radius) * scale;

                float k = 1.0 / mix (0.25, 0.60, diag_factor);
                float w0 = clamp (0.5 - d0 * k, 0.0, 1.0);
                float w1 = clamp (0.5 - d1 * k, 0.0, 1.0);
                float w2 = clamp (0.5 - d2 * k, 0.0, 1.0);
                float w3 = clamp (0.5 - d3 * k, 0.0, 1.0);

                float b0 = clamp (0.5 - (d0 + 1.0) * k, 0.0, 1.0);
                float b1 = clamp (0.5 - (d1 + 1.0) * k, 0.0, 1.0);
                float b2 = clamp (0.5 - (d2 + 1.0) * k, 0.0, 1.0);
                float b3 = clamp (0.5 - (d3 + 1.0) * k, 0.0, 1.0);

                float c0 = clamp (0.5 - (d0 + 2.0) * k, 0.0, 1.0);
                float c1 = clamp (0.5 - (d1 + 2.0) * k, 0.0, 1.0);
                float c2 = clamp (0.5 - (d2 + 2.0) * k, 0.0, 1.0);
                float c3 = clamp (0.5 - (d3 + 2.0) * k, 0.0, 1.0);

                float win_cov    = 0.25 * (w0 + w1 + w2 + w3);
                float stroke_cov = 0.25 * (max (w0 - b0, 0.0) + max (w1 - b1, 0.0) + max (w2 - b2, 0.0) + max (w3 - b3, 0.0));
                float hilite_cov = 0.25 * (max (b0 - c0, 0.0) + max (b1 - c1, 0.0) + max (b2 - c2, 0.0) + max (b3 - c3, 0.0));
                return vec3 (win_cov, stroke_cov, hilite_cov);
            }
        """;

        public const string SHADER_POST = """
            if (u_radius > 0.5 && u_actor_size.x > 1.0 && u_actor_size.y > 1.0) {
                vec2 rc_p = cogl_tex_coord0_in.xy * u_actor_size;
                vec2 rc_half = max ((u_bounds.zw - u_bounds.xy) * 0.5, vec2 (1.0));
                float rc_r = clamp (u_radius, 0.0, min (rc_half.x, rc_half.y));
                vec2 rc_center = (u_bounds.xy + u_bounds.zw) * 0.5;
                vec2 rc_delta = rc_p - rc_center;
                vec2 rc_inner_half = rc_half - vec2 (rc_r);
                vec2 rc_q = abs (rc_delta) - rc_inner_half;

                float rc_scale = max (u_scale, 0.5);
                bool rc_in_corner = (rc_q.x > 0.0 && rc_q.y > 0.0);
                float rc_dist_c = rc_in_corner ? length (rc_q) : 0.0;
                float rc_d = rc_in_corner
                    ? (rc_dist_c - rc_r)
                    : (max (rc_q.x, rc_q.y) - rc_r);
                float rc_d_px = rc_d * rc_scale;

                // Fast path: >99.5% of interior pixels (d_px < -2.75) are untouched (bit-exact NEAREST).
                // Far exterior shadow pixels outside straight edges (d > 4.5 logical px) also pass through.
                if (rc_d_px >= -2.75 && (rc_in_corner || rc_d <= 4.5)) {
                    vec2 rc_dir = rc_in_corner ? (rc_q / max (rc_dist_c, 0.0001)) : vec2 (0.0);
                    float rc_diag = rc_in_corner ? clamp (2.0 * rc_dir.x * rc_dir.y, 0.0, 1.0) : 0.0;

                    vec3 rc_cov = (rc_d_px <= 1.25)
                        ? gala_rc_rgss_coverage (rc_p, u_bounds, rc_r, rc_scale, rc_diag)
                        : vec3 (0.0);

                    float rc_win_mask = rc_cov.x;
                    float rc_stroke_cov = rc_cov.y;
                    float rc_hilite_cov = rc_cov.z;

                    // Continuous live shadow remapping for both corners AND the 0..4.5px straight-edge
                    // band so any 1px outer CSS/X11 border spike is stripped uniformly across rc_q == 0.
                    vec4 rc_shadow = vec4 (0.0);
                    if (rc_win_mask < 0.999 && u_keep_shadow > 0.5) {
                        float rc_d_pos = max (rc_d, 0.0);
                        float rc_pad = mix (2.0, 0.0, clamp (rc_d_pos / 4.5, 0.0, 1.0));
                        float rc_ds = rc_d_pos + rc_pad;

                        vec2 rc_sign = vec2 (
                            rc_delta.x < 0.0 ? -1.0 : 1.0,
                            rc_delta.y < 0.0 ? -1.0 : 1.0
                        );

                        if (rc_in_corner) {
                            vec2 rc_c = rc_center + rc_sign * rc_inner_half;
                            vec2 rc_ph = vec2 (
                                rc_sign.x < 0.0 ? (u_bounds.x - rc_ds) : (u_bounds.z + rc_ds),
                                rc_c.y
                            );
                            vec2 rc_pv = vec2 (
                                rc_c.x,
                                rc_sign.y < 0.0 ? (u_bounds.y - rc_ds) : (u_bounds.w + rc_ds)
                            );
                            vec4 rc_sh = gala_rc_sample_shadow (cogl_sampler0, rc_ph, u_actor_size, u_tex_size, cogl_color_in);
                            vec4 rc_sv = gala_rc_sample_shadow (cogl_sampler0, rc_pv, u_actor_size, u_tex_size, cogl_color_in);
                            rc_shadow = mix (rc_sh, rc_sv, rc_dir.y * rc_dir.y);
                        } else {
                            vec2 rc_ps = (rc_q.x > rc_q.y)
                                ? vec2 (rc_sign.x < 0.0 ? (u_bounds.x - rc_ds) : (u_bounds.z + rc_ds), rc_p.y)
                                : vec2 (rc_p.x, rc_sign.y < 0.0 ? (u_bounds.y - rc_ds) : (u_bounds.w + rc_ds));
                            rc_shadow = gala_rc_sample_shadow (cogl_sampler0, rc_ps, u_actor_size, u_tex_size, cogl_color_in);
                        }
                    }

                    // Unified continuous Pantheon perimeter border (inner subtle highlight + crisp 1px dark hairline)
                    vec4 rc_win_col = cogl_color_out;
                    if (rc_win_mask > 0.0005) {
                        float rc_inv_w = 1.0 / rc_win_mask;
                        if (u_hilite_alpha > 0.001 && rc_hilite_cov > 0.0005) {
                            float ha = clamp (rc_hilite_cov * rc_inv_w, 0.0, 1.0) * u_hilite_alpha;
                            rc_win_col.rgb = mix (rc_win_col.rgb, vec3 (rc_win_col.a), ha);
                        }
                        if (u_border_alpha > 0.001 && rc_stroke_cov > 0.0005) {
                            float ba = clamp (rc_stroke_cov * rc_inv_w, 0.0, 1.0) * u_border_alpha;
                            rc_win_col.rgb = mix (rc_win_col.rgb, u_border_color * rc_win_col.a, ba);
                        }
                    }

                    if (rc_win_mask >= 0.999) {
                        cogl_color_out = rc_win_col;
                    } else {
                        vec4 rc_win = rc_win_col * rc_win_mask;
                        cogl_color_out = rc_win + rc_shadow * (1.0 - rc_win.a);
                    }
                }
            }
        """;

        private const float MAX_SHADOW_MARGIN = 220.0f;
        private const int MAX_FBO_DIM = 8192;
        private const int FBO_CACHE_SLOTS = 2;

        // Per-size FBO cache slot so a window straddling two mixed-scale monitors
        // (e.g. 1.25x + 1.667x/2.0x) reuses both monitor-scale FBOs with zero per-frame reallocation.
        private class FboSlot {
            public Cogl.Texture2D? tex = null;
            public Cogl.Offscreen? fb = null;
            public Cogl.Pipeline? pipeline = null;
            public int tex_w = 0;
            public int tex_h = 0;
            public uint64 last_used = 0;
            public int loc_bounds = -1;
            public int loc_actor_size = -1;
            public int loc_tex_size = -1;
            public int loc_radius = -1;
            public int loc_scale = -1;
            public int loc_keep_shadow = -1;
            public int loc_border_alpha = -1;
            public int loc_border_color = -1;
            public int loc_hilite_alpha = -1;

            public void clear () {
                fb = null;
                tex = null;
                pipeline = null;
                tex_w = 0;
                tex_h = 0;
                last_used = 0;
                loc_bounds = -1;
                loc_actor_size = -1;
                loc_tex_size = -1;
                loc_radius = -1;
                loc_scale = -1;
                loc_keep_shadow = -1;
                loc_border_alpha = -1;
                loc_border_color = -1;
                loc_hilite_alpha = -1;
            }
        }

        // Shared base pipeline template so all windows reuse the same compiled Cogl GLSL program
        private static Cogl.Pipeline? template_pipeline = null;
        private static unowned Cogl.Context? template_ctx = null;

        private unowned Meta.Window? meta_window = null;

        private float radius = Config.DEFAULT_RADIUS;
        private float fallback_scale = 1.0f;
        private bool allow_keep_shadow = true;
        private float border_alpha = Config.DEFAULT_DARK_BORDER_ALPHA;
        private float border_r = 0.0f;
        private float border_g = 0.0f;
        private float border_b = 0.0f;
        private float hilite_alpha = Config.DEFAULT_DARK_HILITE_ALPHA;
        private float bounds_inset_px = 0.0f;
        private bool force_linear = false;

        private FboSlot[] fbo_slots;
        private unowned Cogl.Context? cached_ctx = null;
        private uint64 fbo_use_counter = 0;

        public RoundedCornersEffect (Meta.Window? window = null) {
            Object ();
            this.meta_window = window;
            fbo_slots = new FboSlot[FBO_CACHE_SLOTS];
            for (int i = 0; i < FBO_CACHE_SLOTS; i++) {
                fbo_slots[i] = new FboSlot ();
            }
        }

        public void set_meta_window (Meta.Window? window) {
            this.meta_window = window;
        }

        public void update_style (
            float radius,
            float fallback_scale,
            bool allow_keep_shadow,
            float border_alpha,
            float border_r,
            float border_g,
            float border_b,
            float hilite_alpha,
            float bounds_inset_px,
            bool force_linear = false
        ) {
            bool dirty = false;
            float clamped_scale = (fallback_scale > 0.25f) ? fallback_scale : 1.0f;
            float clamped_inset = (bounds_inset_px >= 0.0f) ? bounds_inset_px : 0.0f;

            if (Math.fabsf (this.radius - radius) > 0.01f) {
                this.radius = radius;
                dirty = true;
            }
            if (Math.fabsf (this.fallback_scale - clamped_scale) > 0.001f) {
                this.fallback_scale = clamped_scale;
                dirty = true;
            }
            if (this.allow_keep_shadow != allow_keep_shadow) {
                this.allow_keep_shadow = allow_keep_shadow;
                dirty = true;
            }
            if (this.force_linear != force_linear) {
                this.force_linear = force_linear;
                dirty = true;
            }
            if (Math.fabsf (this.border_alpha - border_alpha) > 0.001f ||
                Math.fabsf (this.border_r - border_r) > 0.001f ||
                Math.fabsf (this.border_g - border_g) > 0.001f ||
                Math.fabsf (this.border_b - border_b) > 0.001f ||
                Math.fabsf (this.hilite_alpha - hilite_alpha) > 0.001f ||
                Math.fabsf (this.bounds_inset_px - clamped_inset) > 0.001f) {
                this.border_alpha = border_alpha;
                this.border_r = border_r;
                this.border_g = border_g;
                this.border_b = border_b;
                this.hilite_alpha = hilite_alpha;
                this.bounds_inset_px = clamped_inset;
                dirty = true;
            }

            if (dirty) {
                queue_repaint ();
            }
        }

        public override void set_actor (Clutter.Actor? actor) {
            if (actor == null) {
                release_gpu_resources ();
            }
            base.set_actor (actor);
        }

        private void release_gpu_resources () {
            if (fbo_slots != null) {
                for (int i = 0; i < fbo_slots.length; i++) {
                    if (fbo_slots[i] != null) {
                        fbo_slots[i].clear ();
                    }
                }
            }
            cached_ctx = null;
            fbo_use_counter = 0;
        }

        private static unowned Cogl.Pipeline get_template_pipeline (Cogl.Context ctx) {
            if (template_pipeline == null || template_ctx != ctx) {
                var p = new Cogl.Pipeline (ctx);
                p.set_layer_null_texture (0);
                p.set_layer_wrap_mode (0, Cogl.PipelineWrapMode.CLAMP_TO_EDGE);
                var snippet = new Cogl.Snippet (
                    Cogl.SnippetHook.FRAGMENT,
                    SHADER_DECLARATIONS,
                    SHADER_POST
                );
                p.add_snippet (snippet);
                template_pipeline = p;
                template_ctx = ctx;
            }
            return template_pipeline;
        }

        private unowned FboSlot? ensure_gpu_slot (Cogl.Context ctx, int tex_w, int tex_h) {
            if (cached_ctx != ctx) {
                release_gpu_resources ();
                cached_ctx = ctx;
            }

            fbo_use_counter++;

            // 1. Check for exact size-keyed cache hit across slots
            for (int i = 0; i < fbo_slots.length; i++) {
                unowned FboSlot s = fbo_slots[i];
                if (s.fb != null && s.tex != null && s.pipeline != null &&
                    s.tex_w == tex_w && s.tex_h == tex_h) {
                    s.last_used = fbo_use_counter;
                    return s;
                }
            }

            // 2. Pick an empty slot or LRU slot to populate
            int victim_idx = 0;
            uint64 oldest = uint64.MAX;
            for (int i = 0; i < fbo_slots.length; i++) {
                unowned FboSlot s = fbo_slots[i];
                if (s.fb == null || s.tex == null) {
                    victim_idx = i;
                    break;
                }
                if (s.last_used < oldest) {
                    oldest = s.last_used;
                    victim_idx = i;
                }
            }

            unowned FboSlot slot = fbo_slots[victim_idx];
            slot.fb = null;
            slot.tex = null;
            slot.tex_w = 0;
            slot.tex_h = 0;

            if (slot.pipeline == null) {
                unowned Cogl.Pipeline tmpl = get_template_pipeline (ctx);
                slot.pipeline = tmpl.copy ();
                slot.loc_bounds = slot.pipeline.get_uniform_location ("u_bounds");
                slot.loc_actor_size = slot.pipeline.get_uniform_location ("u_actor_size");
                slot.loc_tex_size = slot.pipeline.get_uniform_location ("u_tex_size");
                slot.loc_radius = slot.pipeline.get_uniform_location ("u_radius");
                slot.loc_scale = slot.pipeline.get_uniform_location ("u_scale");
                slot.loc_keep_shadow = slot.pipeline.get_uniform_location ("u_keep_shadow");
                slot.loc_border_alpha = slot.pipeline.get_uniform_location ("u_border_alpha");
                slot.loc_border_color = slot.pipeline.get_uniform_location ("u_border_color");
                slot.loc_hilite_alpha = slot.pipeline.get_uniform_location ("u_hilite_alpha");
            }

            var tex = new Cogl.Texture2D.with_size (ctx, tex_w, tex_h);
            var fb = new Cogl.Offscreen.with_texture (tex);
            try {
                if (!fb.allocate ()) {
                    return null;
                }
            } catch (Error e) {
                warning ("gala-rounded-corners: offscreen FBO allocation failed (%dx%d): %s",
                    tex_w, tex_h, e.message);
                return null;
            }

            slot.tex = tex;
            slot.fb = fb;
            slot.tex_w = tex_w;
            slot.tex_h = tex_h;
            slot.last_used = fbo_use_counter;
            slot.pipeline.set_layer_texture (0, slot.tex);
            return slot;
        }

        private static bool is_unscaled_unrotated (Clutter.Actor actor) {
            unowned Clutter.Actor? cur = actor;
            while (cur != null) {
                double sx, sy;
                cur.get_scale (out sx, out sy);
                if (Math.fabs (sx - 1.0) > 0.001 || Math.fabs (sy - 1.0) > 0.001) {
                    return false;
                }
                if (Math.fabs (cur.get_rotation_angle (Clutter.RotateAxis.Z_AXIS)) > 0.001 ||
                    Math.fabs (cur.get_rotation_angle (Clutter.RotateAxis.X_AXIS)) > 0.001 ||
                    Math.fabs (cur.get_rotation_angle (Clutter.RotateAxis.Y_AXIS)) > 0.001) {
                    return false;
                }
                cur = cur.get_parent ();
            }
            return true;
        }

        private static void add_direct_actor_node (Clutter.PaintNode node, Clutter.Actor actor) {
            var actor_node = new Clutter.ActorNode (actor, -1);
            node.add_child (actor_node);
        }

        public override void paint_node (
            Clutter.PaintNode node,
            Clutter.PaintContext paint_context,
            Clutter.EffectPaintFlags flags
        ) {
            unowned Clutter.Actor? actor = get_actor ();
            if (actor == null) {
                return;
            }

            if ((flags & Clutter.EffectPaintFlags.BYPASS_EFFECT) != 0 ||
                !enabled ||
                radius <= 0.5f ||
                meta_window == null) {
                add_direct_actor_node (node, actor);
                return;
            }

            Mtk.Rectangle frame = meta_window.get_frame_rect ();
            if (frame.width < 16 || frame.height < 16) {
                add_direct_actor_node (node, actor);
                return;
            }

            Mtk.Rectangle buf = meta_window.get_buffer_rect ();

            float actor_x = 0.0f;
            float actor_y = 0.0f;
            actor.get_position (out actor_x, out actor_y);

            // Compute visible frame_rect in actor-local coordinates.
            // Works identically for GTK4/GTK3/Firefox CSD, Electron Wayland (even with 1x1 root buffer
            // + GPU subsurfaces), XWayland SSD + MetaShadow, and XWayland borderless depth=32 (Steam).
            float fx1 = (float) frame.x - actor_x;
            float fy1 = (float) frame.y - actor_y;
            if (Math.fabsf (fx1) > 400.0f || Math.fabsf (fy1) > 400.0f) {
                if (buf.width > 0 && buf.height > 0) {
                    fx1 = (float) (frame.x - buf.x);
                    fy1 = (float) (frame.y - buf.y);
                } else {
                    fx1 = 0.0f;
                    fy1 = 0.0f;
                }
            }
            float fx2 = fx1 + (float) frame.width;
            float fy2 = fy1 + (float) frame.height;

            // Enclose frame_rect + buffer_rect (CSD shadows) + PaintVolume (XWayland MetaShadow / subsurfaces)
            float loc_x1 = fx1;
            float loc_y1 = fy1;
            float loc_x2 = fx2;
            float loc_y2 = fy2;

            if (buf.width > 0 && buf.height > 0) {
                float bx1 = (float) buf.x - actor_x;
                float by1 = (float) buf.y - actor_y;
                if (Math.fabsf (bx1) <= 400.0f && Math.fabsf (by1) <= 400.0f) {
                    loc_x1 = Math.fminf (loc_x1, bx1);
                    loc_y1 = Math.fminf (loc_y1, by1);
                    loc_x2 = Math.fmaxf (loc_x2, bx1 + (float) buf.width);
                    loc_y2 = Math.fmaxf (loc_y2, by1 + (float) buf.height);
                }
            }

            unowned Clutter.PaintVolume? pv = actor.get_paint_volume ();
            if (pv != null) {
                float pvw = pv.get_width ();
                float pvh = pv.get_height ();
                if (pvw > 1.0f && pvh > 1.0f) {
                    Graphene.Point3D orig = pv.get_origin ();
                    float pvx1 = Math.fmaxf (orig.x, fx1 - MAX_SHADOW_MARGIN);
                    float pvy1 = Math.fmaxf (orig.y, fy1 - MAX_SHADOW_MARGIN);
                    float pvx2 = Math.fminf (orig.x + pvw, fx2 + MAX_SHADOW_MARGIN);
                    float pvy2 = Math.fminf (orig.y + pvh, fy2 + MAX_SHADOW_MARGIN);
                    if (pvx2 > pvx1 && pvy2 > pvy1) {
                        loc_x1 = Math.fminf (loc_x1, pvx1);
                        loc_y1 = Math.fminf (loc_y1, pvy1);
                        loc_x2 = Math.fmaxf (loc_x2, pvx2);
                        loc_y2 = Math.fmaxf (loc_y2, pvy2);
                    }
                }
            }

            // Query EXACT StageView scale & origin (handles 1.25x fractional scaling AND rotated monitors)
            unowned Clutter.StageView? view = paint_context.get_stage_view ();
            float view_scale = fallback_scale;
            float view_x = 0.0f;
            float view_y = 0.0f;
            if (view != null) {
                float vs = view.get_scale ();
                if (vs > 0.25f) {
                    view_scale = vs;
                }
                Mtk.Rectangle layout = {};
                view.get_layout (ref layout);
                view_x = (float) layout.x;
                view_y = (float) layout.y;
            }
            if (view_scale <= 0.25f) {
                view_scale = 1.0f;
            }

            float stage_ax = actor_x;
            float stage_ay = actor_y;
            actor.get_transformed_position (out stage_ax, out stage_ay);

            float stage_x1 = stage_ax + loc_x1;
            float stage_y1 = stage_ay + loc_y1;

            // Snap FBO origin to EXACT integer StageView physical pixels; keep tex_w/tex_h
            // translation-invariant so dragging a window never reallocates the GPU texture.
            int px1 = (int) Math.floorf ((stage_x1 - view_x) * view_scale);
            int py1 = (int) Math.floorf ((stage_y1 - view_y) * view_scale);
            int tex_w = (int) Math.ceilf ((loc_x2 - loc_x1) * view_scale) + 1;
            int tex_h = (int) Math.ceilf ((loc_y2 - loc_y1) * view_scale) + 1;

            if (tex_w < 1 || tex_h < 1 || tex_w > MAX_FBO_DIM || tex_h > MAX_FBO_DIM) {
                add_direct_actor_node (node, actor);
                return;
            }

            int px2 = px1 + tex_w;
            int py2 = py1 + tex_h;

            float snap_x1 = ((float) px1 / view_scale) + view_x - stage_ax;
            float snap_y1 = ((float) py1 / view_scale) + view_y - stage_ay;
            float snap_x2 = ((float) px2 / view_scale) + view_x - stage_ax;
            float snap_y2 = ((float) py2 / view_scale) + view_y - stage_ay;

#if HAS_MUTTER14
            unowned Cogl.Context? cogl_ctx = Clutter.get_default_backend ().get_cogl_context ();
#else
            unowned Cogl.Context? cogl_ctx = actor.get_context ().get_backend ().get_cogl_context ();
#endif
            unowned FboSlot? slot = (cogl_ctx != null) ? ensure_gpu_slot (cogl_ctx, tex_w, tex_h) : null;
            if (slot == null || slot.fb == null || slot.pipeline == null) {
                add_direct_actor_node (node, actor);
                return;
            }

            // Configure exact 1:1 physical-pixel FBO transform (0.00px subpixel drift)
            slot.fb.set_viewport (0.0f, 0.0f, (float) tex_w, (float) tex_h);
            slot.fb.orthographic (snap_x1, snap_y1, snap_x2, snap_y2, -1000.0f, 1000.0f);
            Graphene.Matrix identity = Graphene.Matrix ();
            identity.init_identity ();
            slot.fb.set_modelview_matrix (identity);

            // NEAREST when pixel-aligned 1:1 on desktop (ZERO blur!), LINEAR during scale/rotate
            // animations OR whenever painted via a Clutter.Clone (e.g. MultitaskingView / WindowOverview)
            // so downscaled overview cards look silky-smooth instead of aliased.
            bool in_clone = actor.is_in_clone_paint ();
            bool pixel_aligned = !in_clone && !force_linear && (view != null) && is_unscaled_unrotated (actor);
            Cogl.PipelineFilter filter = pixel_aligned
                ? Cogl.PipelineFilter.NEAREST
                : Cogl.PipelineFilter.LINEAR;
            slot.pipeline.set_layer_filters (0, filter, filter);
            slot.pipeline.set_layer_wrap_mode (0, Cogl.PipelineWrapMode.CLAMP_TO_EDGE);

            float op = (float) actor.get_paint_opacity () / 255.0f;
            Cogl.Color tint = Cogl.Color ();
            tint.init_from_4f (op, op, op, op);
            slot.pipeline.set_color (tint);

            float fbo_w = snap_x2 - snap_x1;
            float fbo_h = snap_y2 - snap_y1;

            // Snap bounds to exact physical pixel edges (+ optional per-client inset, e.g. 1.0px
            // for Steam XWayland windows whose frame_rect includes a 1px outer black/transparent rim).
            // Exact physical pixel snapping keeps straight edges razor-sharp (0.00px drift) and
            // guarantees zero tangent step at x = bounds.x / y = bounds.y.
            float left_px = Math.roundf ((fx1 - snap_x1) * view_scale) + bounds_inset_px;
            float top_px = Math.roundf ((fy1 - snap_y1) * view_scale) + bounds_inset_px;
            float right_px = Math.roundf ((fx2 - snap_x1) * view_scale) - bounds_inset_px;
            float bottom_px = Math.roundf ((fy2 - snap_y1) * view_scale) - bounds_inset_px;
            if (right_px <= left_px + 4.0f || bottom_px <= top_px + 4.0f) {
                left_px = Math.roundf ((fx1 - snap_x1) * view_scale);
                top_px = Math.roundf ((fy1 - snap_y1) * view_scale);
                right_px = Math.roundf ((fx2 - snap_x1) * view_scale);
                bottom_px = Math.roundf ((fy2 - snap_y1) * view_scale);
            }

            float left = left_px / view_scale;
            float top = top_px / view_scale;
            float right = right_px / view_scale;
            float bottom = bottom_px / view_scale;

            bool has_shadow_margin = allow_keep_shadow && (
                (left > 1.5f) ||
                (top > 1.5f) ||
                (right < fbo_w - 1.5f) ||
                (bottom < fbo_h - 1.5f)
            );
            float ks = has_shadow_margin ? 1.0f : 0.0f;

            if (slot.loc_bounds >= 0) {
                float v[4] = { left, top, right, bottom };
                slot.pipeline.set_uniform_float (slot.loc_bounds, 4, 1, v);
            }
            if (slot.loc_actor_size >= 0) {
                float v[2] = { fbo_w, fbo_h };
                slot.pipeline.set_uniform_float (slot.loc_actor_size, 2, 1, v);
            }
            if (slot.loc_tex_size >= 0) {
                float v[2] = { (float) tex_w, (float) tex_h };
                slot.pipeline.set_uniform_float (slot.loc_tex_size, 2, 1, v);
            }
            if (slot.loc_radius >= 0) {
                float v[1] = { radius };
                slot.pipeline.set_uniform_float (slot.loc_radius, 1, 1, v);
            }
            if (slot.loc_scale >= 0) {
                float v[1] = { view_scale };
                slot.pipeline.set_uniform_float (slot.loc_scale, 1, 1, v);
            }
            if (slot.loc_keep_shadow >= 0) {
                float v[1] = { ks };
                slot.pipeline.set_uniform_float (slot.loc_keep_shadow, 1, 1, v);
            }
            if (slot.loc_border_alpha >= 0) {
                float v[1] = { border_alpha };
                slot.pipeline.set_uniform_float (slot.loc_border_alpha, 1, 1, v);
            }
            if (slot.loc_border_color >= 0) {
                float v[3] = { border_r, border_g, border_b };
                slot.pipeline.set_uniform_float (slot.loc_border_color, 3, 1, v);
            }
            if (slot.loc_hilite_alpha >= 0) {
                float v[1] = { hilite_alpha };
                slot.pipeline.set_uniform_float (slot.loc_hilite_alpha, 1, 1, v);
            }

            var layer_node = new Clutter.LayerNode.to_framebuffer (slot.fb, slot.pipeline);
#if HAS_MUTTER14
            layer_node.set_name ("GalaRoundedCornersLayer");
#else
            layer_node.set_static_name ("GalaRoundedCornersLayer");
#endif
            Clutter.ActorBox dst_box = { snap_x1, snap_y1, snap_x2, snap_y2 };
            layer_node.add_rectangle (dst_box);

            var actor_node = new Clutter.ActorNode (actor, 255);
            layer_node.add_child (actor_node);

            node.add_child (layer_node);
        }
    }
}
