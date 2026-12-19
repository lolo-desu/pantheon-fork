/*
 * Copyright 2026 pantheon-plus contributors
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * GPU-accelerated macOS Genie Effect ("神奇效果") for window minimize & unminimize.
 *
 * Subclasses Clutter.DeformEffect (backed by Clutter.OffscreenEffect + Cogl.Primitive
 * GPU triangle-strip mesh) so the window actor — including CSD/SSD shadows and any
 * inner effects such as gala-rounded-corners — is rendered once per frame to an
 * offscreen texture and deformed smoothly across a 12x48 vertex grid all the way
 * into the target Dock icon coordinates without bottom clipping.
 */

namespace Gala {
    public class GenieEffect : Clutter.DeformEffect {
        public const string EFFECT_NAME = "gala-genie-effect";
        public const uint MINIMIZE_DURATION_MS = 340;
        public const uint UNMINIMIZE_DURATION_MS = 320;

        private const uint MESH_X_TILES = 12;
        private const uint MESH_Y_TILES = 48;

        private float target_x;
        private float target_y;
        private float icon_width;
        private float box_x_off;
        private float box_y_off;

        private double _progress = 0.0;
        public double progress {
            get {
                return _progress;
            }
            set {
                var clamped = value.clamp (0.0, 1.0);
                if (Math.fabs (_progress - clamped) > 1e-6) {
                    _progress = clamped;
                    frame_params_valid = false;
                    invalidate ();
                }
            }
        }

        // Per-frame cached deformation parameters (recomputed once at vertex (0,0))
        private bool frame_params_valid = false;
        private float cached_local_tx = 0.0f;
        private float cached_local_ty = 0.0f;
        private float cached_cur_top = 0.0f;
        private float cached_cur_bot = 0.0f;
        private float cached_span = 1.0f;
        private float cached_pinch = 0.0f;
        private float cached_half_icon = 24.0f;
        private float cached_fade_alpha = 1.0f;
        private bool cached_toward_top = false;

        private Clutter.Timeline? active_timeline = null;

        public GenieEffect (
            float target_x,
            float target_y,
            float icon_width,
            float box_x_off = 0.0f,
            float box_y_off = 0.0f,
            double initial_progress = 0.0
        ) {
            Object ();
            this.target_x = target_x;
            this.target_y = target_y;
            this.icon_width = Math.fmaxf (icon_width, 24.0f);
            this.box_x_off = box_x_off;
            this.box_y_off = box_y_off;
            this._progress = initial_progress.clamp (0.0, 1.0);
            this.frame_params_valid = false;
            set_n_tiles (MESH_X_TILES, MESH_Y_TILES);
        }

        public void cancel () {
            if (active_timeline != null) {
                var tl = active_timeline;
                active_timeline = null;
                tl.stop ();
            }
        }

        public async bool run_animation (double from_progress, double to_progress, uint duration_ms) {
            cancel ();

            progress = from_progress;

            Clutter.Actor? watched_actor = get_actor ();
            if (!Meta.Prefs.get_gnome_animations () || duration_ms == 0 || watched_actor == null) {
                progress = to_progress;
                return true;
            }

            var timeline = new Clutter.Timeline.for_actor (watched_actor, duration_ms) {
                progress_mode = Clutter.AnimationMode.LINEAR
            };
            active_timeline = timeline;

            bool is_finished = false;

            ulong new_frame_id = timeline.new_frame.connect ((msecs) => {
                double t = timeline.get_progress ();
                progress = from_progress + (to_progress - from_progress) * t;
            });

            ulong stopped_id = timeline.stopped.connect ((_is_finished) => {
                is_finished = _is_finished;
                if (is_finished) {
                    progress = to_progress;
                }
                if (active_timeline == timeline) {
                    active_timeline = null;
                }
                run_animation.callback ();
            });

            ulong destroy_id = 0;
            destroy_id = watched_actor.destroy.connect (() => {
                destroy_id = 0;
                cancel ();
            });

            timeline.start ();

            yield;

            if (new_frame_id != 0) {
                timeline.disconnect (new_frame_id);
            }
            if (stopped_id != 0) {
                timeline.disconnect (stopped_id);
            }
            if (destroy_id != 0 && GLib.SignalHandler.is_connected (watched_actor, destroy_id)) {
                watched_actor.disconnect (destroy_id);
            }
            if (active_timeline == timeline) {
                active_timeline = null;
            }

            return is_finished;
        }

        public override void set_actor (Clutter.Actor? new_actor) {
            if (new_actor == null) {
                cancel ();
            }
            frame_params_valid = false;
            base.set_actor (new_actor);
        }

        public override bool modify_paint_volume (Clutter.PaintVolume volume) {
            unowned var cur_actor = get_actor ();
            if (cur_actor == null) {
                return true;
            }

            float stage_ax = 0.0f;
            float stage_ay = 0.0f;
            cur_actor.get_transformed_position (out stage_ax, out stage_ay);

            float local_tx = target_x - stage_ax;
            float local_ty = target_y - stage_ay;
            float pad = Math.fmaxf (icon_width, 64.0f);

            Clutter.ActorBox target_box = {
                local_tx - pad,
                local_ty - pad,
                local_tx + pad,
                local_ty + pad
            };
            volume.union_box (target_box);
            return true;
        }

        private static inline float clampf (float v, float lo, float hi) {
            return v < lo ? lo : (v > hi ? hi : v);
        }

        private static inline float lerpf (float a, float b, float t) {
            return a + (b - a) * t;
        }

        private static inline float ease_out_quad (float t) {
            float inv = 1.0f - t;
            return 1.0f - inv * inv;
        }

        private static inline float ease_out_cubic (float t) {
            float inv = 1.0f - t;
            return 1.0f - inv * inv * inv;
        }

        private static inline float ease_in_out_cubic (float t) {
            if (t < 0.5f) {
                return 4.0f * t * t * t;
            }
            float f = -2.0f * t + 2.0f;
            return 1.0f - (f * f * f) * 0.5f;
        }

        private void update_frame_params (Clutter.Actor cur_actor, float width, float height) {
            float stage_ax = 0.0f;
            float stage_ay = 0.0f;
            cur_actor.get_transformed_position (out stage_ax, out stage_ay);

            // ClutterOffscreenEffect draws the deformed mesh in offscreen texture space
            // scaled back to actor-local logical coords by (1 / resource_scale) + (x_off, y_off).
            float rscale = Math.fmaxf (cur_actor.get_resource_scale (), 1.0f);

            cached_local_tx = (target_x - stage_ax - box_x_off) * rscale;
            cached_local_ty = (target_y - stage_ay - box_y_off) * rscale;

            float p = (float) _progress;
            cached_toward_top = (cached_local_ty < 0.0f);

            // Two-phase macOS Genie timing:
            //   - Leading edge (bottom for bottom dock) dives to the Dock icon quickly (0.00..0.42)
            //   - Trailing edge (top for bottom dock) holds briefly while the S-curve funnel pinches,
            //     then glides smoothly down into the icon (0.18..1.00)
            float p_lead = ease_out_quad (clampf (p / 0.42f, 0.0f, 1.0f));
            float p_trail = ease_in_out_cubic (clampf ((p - 0.18f) / 0.82f, 0.0f, 1.0f));

            if (!cached_toward_top) {
                cached_cur_top = lerpf (0.0f, cached_local_ty, p_trail);
                cached_cur_bot = lerpf (height, cached_local_ty, p_lead);
                cached_span = Math.fmaxf (cached_local_ty, height * 0.25f);
            } else {
                cached_cur_top = lerpf (0.0f, cached_local_ty, p_lead);
                cached_cur_bot = lerpf (height, cached_local_ty, p_trail);
                cached_span = Math.fmaxf (height - cached_local_ty, height * 0.25f);
            }

            // Pinch-in ramp: 0 distortion at p=0, full hourglass funnel by p=0.52
            cached_pinch = ease_out_cubic (clampf (p / 0.52f, 0.0f, 1.0f));

            // Gently taper icon entry width during the final 25% as the tail slips inside
            float scaled_icon_w = icon_width * rscale;
            float neck_factor = 0.5f;
            if (p > 0.75f) {
                float nt = clampf ((p - 0.75f) / 0.25f, 0.0f, 1.0f);
                neck_factor = lerpf (0.5f, 0.20f, nt * nt);
            }
            cached_half_icon = scaled_icon_w * neck_factor;

            // Keep window 100% solid through the funnel, fade only in the final 15%
            if (p > 0.85f) {
                float ft = clampf ((p - 0.85f) / 0.15f, 0.0f, 1.0f);
                cached_fade_alpha = clampf (1.0f - ft * ft, 0.0f, 1.0f);
            } else {
                cached_fade_alpha = 1.0f;
            }

            frame_params_valid = true;
        }

#if HAS_MUTTER47
        public override void deform_vertex (float width, float height, Clutter.TextureVertex vertex) {
#else
        public override void deform_vertex (float width, float height, Cogl.TextureVertex vertex) {
#endif
            unowned var cur_actor = get_actor ();
            if (cur_actor == null || width <= 1.0f || height <= 1.0f || _progress <= 1e-5) {
                return;
            }

            if ((vertex.tx == 0.0f && vertex.ty == 0.0f) || !frame_params_valid) {
                update_frame_params (cur_actor, width, height);
            }

            float u = vertex.tx;
            float v = vertex.ty;

            float y = lerpf (cached_cur_top, cached_cur_bot, v);
            float s = !cached_toward_top
                ? clampf (y / cached_span, 0.0f, 1.0f)
                : clampf ((height - y) / cached_span, 0.0f, 1.0f);

            // Smooth cosine S-curve (authentic macOS Genie bottleneck)
            float bend = 0.5f - 0.5f * Math.cosf ((float) Math.PI * s);
            float k = bend * cached_pinch;

            float left_x = lerpf (0.0f, cached_local_tx - cached_half_icon, k);
            float right_x = lerpf (width, cached_local_tx + cached_half_icon, k);

            vertex.x = lerpf (left_x, right_x, u);
            vertex.y = y;

            if (cached_fade_alpha < 0.999f) {
                float a = vertex.color.get_alpha () * cached_fade_alpha;
                vertex.color.init_from_4f (a, a, a, a);
            }
        }
    }
}
