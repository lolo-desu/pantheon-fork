/*
 * DynamicIcons.vala — HiDPI Cairo animated vector icon library for Pantheon Control Center.
 * Uses Gtk.DrawingArea + add_tick_callback with 0% idle CPU usage:
 *   - One-shot state transitions run 160-220ms cubic ease-out then remove the tick callback.
 *   - Continuous animations (connecting pulse, caffeine steam, Wi-Fi scan spin) run ONLY
 *     when active AND mapped, and stop immediately on unmap or popover close.
 *   - Automatically follows widget.get_color() for panel light/dark contrast & CSS drop-shadow.
 * SPDX-License-Identifier: MIT
 */

namespace PantheonControlCenter {

    public abstract class AnimatedVectorIcon : Gtk.DrawingArea {
        private uint tick_id = 0;
        private int64 anim_start_us = 0;
        private int64 anim_duration_us = 180000;
        private bool continuous_mode = false;
        protected bool is_animating = false;

        public bool has_active_tick {
            get { return tick_id != 0; }
        }

        protected AnimatedVectorIcon (int size = 16) {
#if WINGPANEL_GTK3
            set_size_request (size, size);
#else
            content_width = size;
            content_height = size;
#endif
            halign = Gtk.Align.CENTER;
            valign = Gtk.Align.CENTER;

#if WINGPANEL_GTK3
            draw.connect ((cr) => {
                on_draw (this, cr, get_allocated_width (), get_allocated_height ());
                return false;
            });
#else
            set_draw_func (on_draw);
#endif
            unmap.connect (() => {
                stop_animation (true);
            });
        }

        public override void dispose () {
            stop_animation (false);
            base.dispose ();
        }

        protected static double ease_out_cubic (double t) {
            double c = t.clamp (0.0, 1.0);
            double inv = 1.0 - c;
            return 1.0 - inv * inv * inv;
        }

        protected static double lerp (double a, double b, double t) {
            return a + (b - a) * t;
        }

        protected void start_transition (int duration_ms = 180) {
            if (!get_mapped ()) {
                finish_transition ();
                queue_draw ();
                return;
            }
            continuous_mode = false;
            anim_duration_us = (int64) duration_ms * 1000;
            anim_start_us = 0;
            is_animating = true;
            ensure_tick ();
            queue_draw ();
        }

        protected void set_continuous (bool enable) {
            if (enable && get_mapped ()) {
                if (!continuous_mode || tick_id == 0) {
                    continuous_mode = true;
                    anim_start_us = 0;
                    is_animating = true;
                    ensure_tick ();
                }
            } else {
                if (continuous_mode) {
                    continuous_mode = false;
                    stop_animation (true);
                }
            }
        }

        public void stop_animation (bool snap_end = true) {
            if (tick_id != 0) {
                remove_tick_callback (tick_id);
                tick_id = 0;
            }
            continuous_mode = false;
            is_animating = false;
            if (snap_end) {
                finish_transition ();
            }
            queue_draw ();
        }

        private void ensure_tick () {
            if (tick_id != 0) {
                return;
            }
            tick_id = add_tick_callback ((widget, clock) => {
                int64 now = clock.get_frame_time ();
                if (anim_start_us == 0) {
                    anim_start_us = now;
                }
                int64 elapsed = now - anim_start_us;
                if (continuous_mode) {
                    on_continuous_tick ((double) elapsed / 1000000.0);
                    queue_draw ();
                    return Source.CONTINUE;
                }
                double raw_t = (anim_duration_us > 0)
                    ? ((double) elapsed / (double) anim_duration_us)
                    : 1.0;
                double t = ease_out_cubic (raw_t);
                on_transition_tick (t);
                queue_draw ();
                if (raw_t >= 1.0) {
                    finish_transition ();
                    is_animating = false;
                    tick_id = 0;
                    return Source.REMOVE;
                }
                return Source.CONTINUE;
            });
        }

        protected virtual void on_transition_tick (double eased_t) {}
        protected virtual void on_continuous_tick (double elapsed_sec) {}
        protected virtual void finish_transition () {}

        private void on_draw (Gtk.DrawingArea area, Cairo.Context cr, int width, int height) {
            if (width <= 0 || height <= 0) {
                return;
            }
#if WINGPANEL_GTK3
            var style_ctx = get_style_context ();
            var rgba = style_ctx.get_color (style_ctx.get_state ());
#else
            var rgba = get_color ();
#endif
            cr.save ();
            double scale = double.min ((double) width, (double) height) / 16.0;
            double ox = ((double) width - 16.0 * scale) * 0.5;
            double oy = ((double) height - 16.0 * scale) * 0.5;
            cr.translate (ox, oy);
            cr.scale (scale, scale);
            cr.set_line_cap (Cairo.LineCap.ROUND);
            cr.set_line_join (Cairo.LineJoin.ROUND);
            draw_vector (cr, rgba);
            cr.restore ();
        }

        protected abstract void draw_vector (Cairo.Context cr, Gdk.RGBA c);
    }

    // =========================================================================
    // 1. DynamicNetworkIcon — Ethernet / Wi-Fi 3-arc signal / Connecting pulse / Disconnected slash
    // =========================================================================
    public class DynamicNetworkIcon : AnimatedVectorIcon {
        private NetworkPrimaryType mode = NetworkPrimaryType.DISCONNECTED;
        private double cur_strength = 0.0;
        private double from_strength = 0.0;
        private double target_strength = 0.0;

        private double cur_slash = 1.0;
        private double from_slash = 1.0;
        private double target_slash = 1.0;

        private double pulse_phase = 0.0;
        private bool connecting = false;

        public DynamicNetworkIcon (int size = 16) {
            base (size);
        }

        public void set_state (NetworkPrimaryType new_mode, int strength_pct) {
            double new_str = ((double) strength_pct / 100.0).clamp (0.0, 1.0);
            bool new_conn = (new_mode == NetworkPrimaryType.CONNECTING);
            double new_slash = (new_mode == NetworkPrimaryType.DISCONNECTED) ? 1.0 : 0.0;

            bool changed = (new_mode != mode) ||
                           ((new_str - target_strength).abs () > 0.03) ||
                           ((new_slash - target_slash).abs () > 0.01) ||
                           (new_conn != connecting);
            if (!changed) {
                return;
            }

            mode = new_mode;
            connecting = new_conn;
            from_strength = cur_strength;
            target_strength = new_str;
            from_slash = cur_slash;
            target_slash = new_slash;

            if (connecting) {
                set_continuous (true);
            } else {
                set_continuous (false);
                start_transition (200);
            }
        }

        public void set_wifi_strength_only (int strength_pct, bool is_active = false) {
            mode = NetworkPrimaryType.WIFI;
            connecting = false;
            cur_strength = target_strength = ((double) strength_pct / 100.0).clamp (0.0, 1.0);
            cur_slash = target_slash = 0.0;
            stop_animation (true);
        }

        protected override void on_transition_tick (double t) {
            cur_strength = lerp (from_strength, target_strength, t);
            cur_slash = lerp (from_slash, target_slash, t);
        }

        protected override void on_continuous_tick (double elapsed_sec) {
            pulse_phase = elapsed_sec * 3.8;
            cur_slash = 0.0;
        }

        protected override void finish_transition () {
            cur_strength = target_strength;
            cur_slash = target_slash;
        }

        protected override void draw_vector (Cairo.Context cr, Gdk.RGBA c) {
            if (mode == NetworkPrimaryType.ETHERNET) {
                draw_ethernet (cr, c);
                return;
            }

            // Wi-Fi / Connecting / Disconnected arcs (calibrated ~12u optical height to match system icons)
            double cx = 8.0;
            double cy = 13.0;
            double a_start = -Math.PI * 0.77;
            double a_end = -Math.PI * 0.23;

            double[] radii = { 3.4, 6.2, 9.0 };
            double[] thresholds = { 0.15, 0.45, 0.75 };

            // Base dot
            double dot_alpha = (mode == NetworkPrimaryType.DISCONNECTED) ? 0.42 : 1.0;
            if (connecting) {
                dot_alpha = 0.55 + 0.45 * (0.5 + 0.5 * Math.sin (pulse_phase));
            }
            cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * dot_alpha);
            cr.arc (cx, cy, 1.35, 0.0, Math.PI * 2.0);
            cr.fill ();

            cr.set_line_width (1.60);
            for (int i = 0; i < 3; i++) {
                double level;
                if (connecting) {
                    double wave = 0.5 + 0.5 * Math.sin (pulse_phase - (double) (i + 1) * 0.95);
                    level = 0.28 + 0.72 * wave;
                } else if (mode == NetworkPrimaryType.DISCONNECTED) {
                    level = 0.28;
                } else {
                    double span = ((cur_strength - (thresholds[i] - 0.20)) / 0.25).clamp (0.0, 1.0);
                    level = 0.24 + 0.76 * span;
                }
                double r = radii[i] + (level - 1.0) * 0.15;
                cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * level);
                cr.new_sub_path ();
                cr.arc (cx, cy, r, a_start, a_end);
                cr.stroke ();
            }

            // Animated disconnect slash
            if (cur_slash > 0.01) {
                double x0 = 2.6;
                double y0 = 2.6;
                double x1 = lerp (x0, 13.4, cur_slash);
                double y1 = lerp (y0, 13.4, cur_slash);
                cr.set_line_width (1.65);
                cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * (0.95 * cur_slash));
                cr.move_to (x0, y0);
                cr.line_to (x1, y1);
                cr.stroke ();
            }
        }

        private static void draw_ethernet (Cairo.Context cr, Gdk.RGBA c) {
            cr.set_source_rgba (c.red, c.green, c.blue, c.alpha);

            // Pixel-aligned elementary OS wired topology (solid rounded terminals + crisp bus)
            // Top node block (x=5.5..10.5, y=1.5..5.5)
            rounded_rect (cr, 5.5, 1.5, 5.0, 4.0, 1.0);
            cr.fill ();

            // Trunk + bus + drops snapped cleanly to pixel grid
            cr.set_line_width (1.5);
            cr.move_to (8.0, 5.2);
            cr.line_to (8.0, 8.5);
            cr.move_to (3.75, 8.5);
            cr.line_to (12.25, 8.5);
            cr.move_to (3.75, 8.5);
            cr.line_to (3.75, 11.0);
            cr.move_to (12.25, 8.5);
            cr.line_to (12.25, 11.0);
            cr.stroke ();

            // Bottom-left and bottom-right terminal blocks
            rounded_rect (cr, 1.5, 10.5, 4.5, 3.8, 0.9);
            cr.fill ();
            rounded_rect (cr, 10.0, 10.5, 4.5, 3.8, 0.9);
            cr.fill ();
        }

        private static void rounded_rect (Cairo.Context cr, double x, double y, double w, double h, double r) {
            cr.new_sub_path ();
            cr.arc (x + w - r, y + r, r, -Math.PI * 0.5, 0);
            cr.arc (x + w - r, y + h - r, r, 0, Math.PI * 0.5);
            cr.arc (x + r, y + h - r, r, Math.PI * 0.5, Math.PI);
            cr.arc (x + r, y + r, r, Math.PI, Math.PI * 1.5);
            cr.close_path ();
        }
    }

    // =========================================================================
    // 2. DynamicVolumeIcon — Speaker + 3 smooth acoustic wave arcs + mute slash
    // =========================================================================
    public class DynamicVolumeIcon : AnimatedVectorIcon {
        private double cur_vol = 0.5;
        private double from_vol = 0.5;
        private double target_vol = 0.5;

        private double cur_mute = 0.0;
        private double from_mute = 0.0;
        private double target_mute = 0.0;

        public DynamicVolumeIcon (int size = 16) {
            base (size);
        }

        public void set_state (double volume_frac, bool muted) {
            double nv = volume_frac.clamp (0.0, 1.5);
            double nm = (muted || nv <= 0.005) ? 1.0 : 0.0;
            if ((nv - target_vol).abs () < 0.008 && (nm - target_mute).abs () < 0.01) {
                return;
            }
            from_vol = cur_vol;
            target_vol = nv;
            from_mute = cur_mute;
            target_mute = nm;
            start_transition (165);
        }

        protected override void on_transition_tick (double t) {
            cur_vol = lerp (from_vol, target_vol, t);
            cur_mute = lerp (from_mute, target_mute, t);
        }

        protected override void finish_transition () {
            cur_vol = target_vol;
            cur_mute = target_mute;
        }

        protected override void draw_vector (Cairo.Context cr, Gdk.RGBA c) {
            // Crisp elementary speaker body (calibrated ~11.4u optical height to match Wi-Fi & Sliders)
            double body_alpha = lerp (1.0, 0.72, cur_mute);
            cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * body_alpha);
            cr.new_path ();
            cr.move_to (1.2, 5.3);
            cr.line_to (3.7, 5.3);
            cr.line_to (6.8, 2.3);
            cr.line_to (6.8, 13.7);
            cr.line_to (3.7, 10.7);
            cr.line_to (1.2, 10.7);
            cr.close_path ();
            cr.fill ();

            // 3 acoustic arcs with subtle inactive guide rings (keeps optical size constant like Wi-Fi)
            double wave_vis = 1.0 - cur_mute;
            if (wave_vis > 0.01) {
                double[] radii = { 2.5, 5.1, 7.7 };
                double[] lo = { 0.01, 0.30, 0.65 };
                double[] hi = { 0.22, 0.55, 0.92 };
                double a_start = -Math.PI * 0.34;
                double a_end = Math.PI * 0.34;

                cr.set_line_width (1.48);
                for (int i = 0; i < 3; i++) {
                    double tier = ((cur_vol - lo[i]) / (hi[i] - lo[i])).clamp (0.0, 1.0);
                    double level = 0.22 + 0.78 * tier;
                    double alpha = level * wave_vis;
                    if (alpha < 0.02) {
                        continue;
                    }
                    double r = radii[i] - (1.0 - tier) * 0.25;
                    cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * alpha);
                    cr.new_sub_path ();
                    cr.arc (7.0, 8.0, r, a_start, a_end);
                    cr.stroke ();
                }
            }

            // Crisp mute cross on the right side
            if (cur_mute > 0.01) {
                cr.set_line_width (1.65);
                cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * cur_mute);
                double x0 = 9.2;
                double y0 = 5.4;
                double x1 = lerp (x0, 14.4, cur_mute);
                double y1 = lerp (y0, 10.6, cur_mute);
                cr.move_to (x0, y0);
                cr.line_to (x1, y1);
                cr.stroke ();

                double rx0 = 14.4;
                double ry0 = 5.4;
                double rx1 = lerp (rx0, 9.2, cur_mute);
                double ry1 = lerp (ry0, 10.6, cur_mute);
                cr.move_to (rx0, ry0);
                cr.line_to (rx1, ry1);
                cr.stroke ();
            }
        }
    }

    // =========================================================================
    // 3. DynamicControlIcon — Refined Pantheon dual-slider emblem
    //    Top knob reflects active system toggles (DND / Night Light / Caffeine);
    //    bottom knob glides smoothly when Control Center opens/closes.
    // =========================================================================
    public class DynamicControlIcon : AnimatedVectorIcon {
        private double cur_open = 0.0;
        private double from_open = 0.0;
        private double target_open = 0.0;

        private double cur_active = 0.0;
        private double from_active = 0.0;
        private double target_active = 0.0;

        public DynamicControlIcon (int size = 16) {
            base (size);
        }

        public void set_open (bool open) {
            double target = open ? 1.0 : 0.0;
            if ((target - target_open).abs () < 0.01) {
                return;
            }
            from_open = cur_open;
            target_open = target;
            from_active = cur_active;
            start_transition (190);
        }

        public void set_active_state (bool active) {
            double target = active ? 1.0 : 0.0;
            if ((target - target_active).abs () < 0.01) {
                return;
            }
            from_active = cur_active;
            target_active = target;
            from_open = cur_open;
            start_transition (200);
        }

        protected override void on_transition_tick (double t) {
            cur_open = lerp (from_open, target_open, t);
            cur_active = lerp (from_active, target_active, t);
        }

        protected override void finish_transition () {
            cur_open = target_open;
            cur_active = target_active;
        }

        protected override void draw_vector (Cairo.Context cr, Gdk.RGBA c) {
            double top_y = 4.3;
            double bot_y = 11.7;
            double left_x = 1.4;
            double right_x = 14.6;
            double knob_r = 2.3;

            double top_rest = lerp (5.2, 10.8, cur_active);
            double top_kx = lerp (top_rest, 16.0 - top_rest, cur_open);
            double bot_kx = lerp (5.2, 10.8, cur_open);

            draw_slider_row (cr, c, left_x, right_x, top_y, top_kx, knob_r, cur_active > 0.5);
            draw_slider_row (cr, c, left_x, right_x, bot_y, bot_kx, knob_r, cur_open > 0.5);
        }

        private static void draw_slider_row (
            Cairo.Context cr,
            Gdk.RGBA c,
            double x0,
            double x1,
            double y,
            double kx,
            double r,
            bool filled_knob
        ) {
            cr.set_line_width (1.6);
            cr.set_source_rgba (c.red, c.green, c.blue, c.alpha);

            if (kx - r - 0.9 > x0) {
                cr.move_to (x0, y);
                cr.line_to (kx - r - 0.9, y);
                cr.stroke ();
            }
            if (kx + r + 0.9 < x1) {
                cr.move_to (kx + r + 0.9, y);
                cr.line_to (x1, y);
                cr.stroke ();
            }

            if (filled_knob) {
                cr.new_sub_path ();
                cr.arc (kx, y, r, 0.0, Math.PI * 2.0);
                cr.fill ();
            } else {
                cr.set_line_width (1.6);
                cr.new_sub_path ();
                cr.arc (kx, y, r - 0.2, 0.0, Math.PI * 2.0);
                cr.stroke ();
            }
        }
    }

    // =========================================================================
    // 4. DynamicDarkModeIcon — Sun rays <-> Crescent Moon smooth morph + rotation
    // =========================================================================
    public class DynamicDarkModeIcon : AnimatedVectorIcon {
        private double cur_dark = 0.0;
        private double from_dark = 0.0;
        private double target_dark = 0.0;

        public DynamicDarkModeIcon (int size = 18) {
            base (size);
        }

        public void set_active (bool dark) {
            double target = dark ? 1.0 : 0.0;
            if ((target - target_dark).abs () < 0.01) {
                return;
            }
            from_dark = cur_dark;
            target_dark = target;
            start_transition (210);
        }

        protected override void on_transition_tick (double t) {
            cur_dark = lerp (from_dark, target_dark, t);
        }

        protected override void finish_transition () {
            cur_dark = target_dark;
        }

        protected override void draw_vector (Cairo.Context cr, Gdk.RGBA c) {
            cr.save ();
            cr.translate (8.0, 8.0);
            cr.rotate (lerp (0.0, Math.PI * 0.08, cur_dark));

            // Sun rays fade and shrink as it turns into moon
            double ray_vis = (1.0 - cur_dark * 1.4).clamp (0.0, 1.0);
            if (ray_vis > 0.01) {
                cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * ray_vis);
                cr.set_line_width (1.4);
                for (int i = 0; i < 8; i++) {
                    double ang = (double) i * (Math.PI / 4.0);
                    double r0 = lerp (4.6, 5.1, ray_vis);
                    double r1 = lerp (5.0, 6.7, ray_vis);
                    cr.move_to (Math.cos (ang) * r0, Math.sin (ang) * r0);
                    cr.line_to (Math.cos (ang) * r1, Math.sin (ang) * r1);
                    cr.stroke ();
                }
            }

            // Core disc -> classic tilted waxing crescent via push_group + DEST_OUT
            double main_r = lerp (3.2, 5.5, cur_dark);
            cr.push_group ();
            cr.set_source_rgba (c.red, c.green, c.blue, c.alpha);
            cr.arc (0.0, 0.0, main_r, 0.0, Math.PI * 2.0);
            cr.fill ();

            if (cur_dark > 0.05) {
                cr.set_operator (Cairo.Operator.DEST_OUT);
                double cut_dx = lerp (7.6, 2.35, cur_dark);
                double cut_dy = lerp (-3.2, -1.35, cur_dark);
                double cut_r = lerp (2.0, 4.45, cur_dark);
                cr.set_source_rgba (0.0, 0.0, 0.0, 1.0);
                cr.arc (cut_dx, cut_dy, cut_r, 0.0, Math.PI * 2.0);
                cr.fill ();
            }
            cr.pop_group_to_source ();
            cr.paint ();
            cr.restore ();
        }
    }

    // =========================================================================
    // 5. DynamicNightLightIcon — Warm eye-care night-light glow transition
    // =========================================================================
    public class DynamicNightLightIcon : AnimatedVectorIcon {
        private double cur_on = 0.0;
        private double from_on = 0.0;
        private double target_on = 0.0;

        public DynamicNightLightIcon (int size = 18) {
            base (size);
        }

        public void set_active (bool active) {
            double target = active ? 1.0 : 0.0;
            if ((target - target_on).abs () < 0.01) {
                return;
            }
            from_on = cur_on;
            target_on = target;
            start_transition (200);
        }

        protected override void on_transition_tick (double t) {
            cur_on = lerp (from_on, target_on, t);
        }

        protected override void finish_transition () {
            cur_on = target_on;
        }

        protected override void draw_vector (Cairo.Context cr, Gdk.RGBA c) {
            // Pure monochrome Pantheon night-light glyph (zero color-clashing halo)
            cr.set_source_rgba (c.red, c.green, c.blue, c.alpha);
            cr.set_line_width (1.45);
            cr.arc (8.0, 8.0, 4.0, 0.0, Math.PI * 2.0);
            cr.stroke ();

            // Inner crescent fill smoothly expands when enabled
            if (cur_on > 0.02) {
                cr.save ();
                cr.arc (8.0, 8.0, 3.6, 0.0, Math.PI * 2.0);
                cr.clip ();
                cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * (0.30 + 0.70 * cur_on));
                cr.arc (lerp (11.6, 9.5, cur_on), 8.0, 3.6, 0.0, Math.PI * 2.0);
                cr.fill ();
                cr.restore ();
            }

            // 8 crisp radial rays expand smoothly when active
            double r0 = 5.4;
            double r1 = lerp (6.1, 7.0, cur_on);
            cr.set_line_width (1.35);
            cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * (0.65 + 0.35 * cur_on));
            for (int i = 0; i < 8; i++) {
                double ang = (double) i * (Math.PI * 0.25);
                cr.move_to (8.0 + Math.cos (ang) * r0, 8.0 + Math.sin (ang) * r0);
                cr.line_to (8.0 + Math.cos (ang) * r1, 8.0 + Math.sin (ang) * r1);
                cr.stroke ();
            }
        }
    }

    // =========================================================================
    // 6. DynamicDndIcon — Notification bell <-> muted slash with gentle wobble
    // =========================================================================
    public class DynamicDndIcon : AnimatedVectorIcon {
        private double cur_dnd = 0.0;
        private double from_dnd = 0.0;
        private double target_dnd = 0.0;
        private double wobble = 0.0;

        public DynamicDndIcon (int size = 18) {
            base (size);
        }

        public void set_active (bool dnd) {
            double target = dnd ? 1.0 : 0.0;
            if ((target - target_dnd).abs () < 0.01) {
                return;
            }
            from_dnd = cur_dnd;
            target_dnd = target;
            start_transition (220);
        }

        protected override void on_transition_tick (double t) {
            cur_dnd = lerp (from_dnd, target_dnd, t);
            wobble = Math.sin (t * Math.PI * 2.5) * (1.0 - t) * 0.16;
        }

        protected override void finish_transition () {
            cur_dnd = target_dnd;
            wobble = 0.0;
        }

        protected override void draw_vector (Cairo.Context cr, Gdk.RGBA c) {
            cr.save ();
            cr.translate (8.0, 3.0);
            cr.rotate (wobble);
            cr.translate (-8.0, -3.0);

            cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * lerp (1.0, 0.88, cur_dnd));
            cr.set_line_width (1.42);

            // Bell dome
            cr.new_path ();
            cr.move_to (4.2, 10.6);
            cr.curve_to (4.2, 6.2, 5.2, 3.8, 8.0, 3.8);
            cr.curve_to (10.8, 3.8, 11.8, 6.2, 11.8, 10.6);
            cr.line_to (12.8, 11.8);
            cr.line_to (3.2, 11.8);
            cr.close_path ();
            cr.stroke ();

            // Top stem & bottom clapper
            cr.move_to (8.0, 2.3);
            cr.line_to (8.0, 3.6);
            cr.stroke ();

            cr.new_sub_path ();
            cr.arc (8.0, 12.6, 1.15, 0.0, Math.PI);
            cr.stroke ();

            cr.restore ();

            // Animated slash when DND is active
            if (cur_dnd > 0.01) {
                cr.set_line_width (1.6);
                cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * cur_dnd);
                double x0 = 2.8;
                double y0 = 2.8;
                double x1 = lerp (x0, 13.2, cur_dnd);
                double y1 = lerp (y0, 13.2, cur_dnd);
                cr.move_to (x0, y0);
                cr.line_to (x1, y1);
                cr.stroke ();
            }
        }
    }

    // =========================================================================
    // 7. DynamicCaffeineIcon — Coffee cup with gentle steam ONLY when active & popover open
    // =========================================================================
    public class DynamicCaffeineIcon : AnimatedVectorIcon {
        private bool active = false;
        private bool allow_steam = false;
        private double steam_t = 0.0;

        public DynamicCaffeineIcon (int size = 18) {
            base (size);
            map.connect (() => {
                update_steam_loop ();
            });
        }

        public void set_active (bool is_active) {
            if (active == is_active) {
                return;
            }
            active = is_active;
            update_steam_loop ();
            queue_draw ();
        }

        public void set_animation_allowed (bool allowed) {
            if (allow_steam == allowed) {
                return;
            }
            allow_steam = allowed;
            update_steam_loop ();
        }

        private void update_steam_loop () {
            set_continuous (active && allow_steam);
        }

        protected override void on_continuous_tick (double elapsed_sec) {
            steam_t = elapsed_sec;
        }

        protected override void draw_vector (Cairo.Context cr, Gdk.RGBA c) {
            cr.set_source_rgba (c.red, c.green, c.blue, c.alpha);
            cr.set_line_width (1.42);

            // Cup body
            cr.new_path ();
            cr.move_to (3.0, 6.4);
            cr.line_to (11.2, 6.4);
            cr.line_to (10.6, 11.2);
            cr.curve_to (10.4, 12.6, 9.2, 13.2, 7.1, 13.2);
            cr.curve_to (5.0, 13.2, 3.8, 12.6, 3.6, 11.2);
            cr.close_path ();
            if (active) {
                cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * 0.22);
                cr.fill_preserve ();
                cr.set_source_rgba (c.red, c.green, c.blue, c.alpha);
            }
            cr.stroke ();

            // Handle
            cr.new_sub_path ();
            cr.move_to (11.1, 7.3);
            cr.curve_to (13.6, 7.3, 13.6, 10.6, 10.8, 10.6);
            cr.stroke ();

            // Saucer line
            cr.move_to (2.4, 14.5);
            cr.line_to (12.0, 14.5);
            cr.stroke ();

            // Gentle animated steam wisps when active
            if (active) {
                cr.set_line_width (1.2);
                for (int i = 0; i < 2; i++) {
                    double bx = (i == 0) ? 5.6 : 8.6;
                    double ph = steam_t * 2.4 + (double) i * 1.8;
                    double drift = Math.sin (ph) * 0.65;
                    double alpha = 0.55 + 0.35 * (0.5 + 0.5 * Math.cos (ph));
                    cr.set_source_rgba (c.red, c.green, c.blue, c.alpha * alpha);
                    cr.move_to (bx, 4.9);
                    cr.curve_to (bx + drift, 3.9, bx - drift, 3.0, bx + drift * 0.4, 2.0);
                    cr.stroke ();
                }
            }
        }
    }

    // =========================================================================
    // 8. DynamicRefreshIcon — Smooth rotating refresh icon (replaces broken GTK 4.24 GtkSpinner)
    // =========================================================================
    public class DynamicRefreshIcon : AnimatedVectorIcon {
        private bool spinning = false;
        private double angle = 0.0;

        public DynamicRefreshIcon (int size = 15) {
            base (size);
        }

        public void set_spinning (bool spin) {
            if (spinning == spin) {
                return;
            }
            spinning = spin;
            if (spinning) {
                set_continuous (true);
            } else {
                set_continuous (false);
                angle = 0.0;
                queue_draw ();
            }
        }

        protected override void on_continuous_tick (double elapsed_sec) {
            angle = elapsed_sec * Math.PI * 2.2;
        }

        protected override void draw_vector (Cairo.Context cr, Gdk.RGBA c) {
            cr.save ();
            cr.translate (8.0, 8.0);
            cr.rotate (angle);

            cr.set_source_rgba (c.red, c.green, c.blue, c.alpha);
            cr.set_line_width (1.5);

            // 280-degree circular arc
            cr.new_sub_path ();
            cr.arc (0.0, 0.0, 5.0, -Math.PI * 0.35, Math.PI * 1.20);
            cr.stroke ();

            // Arrowhead at -0.35 * PI
            double ax = Math.cos (-Math.PI * 0.35) * 5.0;
            double ay = Math.sin (-Math.PI * 0.35) * 5.0;
            cr.move_to (ax - 2.6, ay - 0.4);
            cr.line_to (ax + 0.3, ay + 0.2);
            cr.line_to (ax - 0.4, ay - 2.6);
            cr.stroke ();

            cr.restore ();
        }
    }
}
