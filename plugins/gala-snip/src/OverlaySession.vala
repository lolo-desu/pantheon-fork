/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Full-stage compositor-native modal screenshot overlay.
 * Stacks at the very top of Gala's wm.ui_group with wm.push_modal(this, true)
 * so no other window can ever cover it, steal focus, or intercept input.
 */

namespace GalaSnip {

    public enum SessionState {
        IDLE,
        DRAGGING_NEW,
        SELECTED,
        MOVING,
        RESIZING,
        FLASHING
    }

    public enum ResizeHandle {
        NONE = -1,
        NW = 0,
        N = 1,
        NE = 2,
        E = 3,
        SE = 4,
        S = 5,
        SW = 6,
        W = 7
    }

    public class OverlaySession : Clutter.Actor {
        private unowned Gala.WindowManager wm;
        private CaptureManager capture;
        private WindowDetector detector;
        private Gala.ModalProxy? modal_proxy = null;
        private ulong ui_child_added_id = 0;
        private uint warmup_idle_id = 0;

        private bool active = false;
        private bool dark_mode = true;
        private PantheonPlus.AccentPalette accent = PantheonPlus.AccentPalette.for_name ("blueberry");
        private SessionState state = SessionState.IDLE;

        // GPU backdrop layer (1 actor per monitor, 1:1 physical pixel texture)
        private GenericArray<Clutter.Actor> backdrop_actors;

        // 4-quad GPU dimmed scrim (zero redraw cost at 200Hz!)
        private Clutter.Actor scrim_top;
        private Clutter.Actor scrim_bottom;
        private Clutter.Actor scrim_left;
        private Clutter.Actor scrim_right;

        // 4 GPU selection border strips (crisp elementary Blueberry)
        private Clutter.Actor border_top;
        private Clutter.Actor border_bottom;
        private Clutter.Actor border_left;
        private Clutter.Actor border_right;

        // 8 tactile resize handles + HiDPI widgets
        private HandleDotActor[] handles;
        private DimBadgeActor dim_badge;
        private LoupeActor loupe;
        private ToolbarActor toolbar;
        private VignettePulseActor vignette;

        // Active selection in stage coordinates
        private bool has_sel = false;
        private double sel_x1 = 0.0;
        private double sel_y1 = 0.0;
        private double sel_x2 = 0.0;
        private double sel_y2 = 0.0;

        // Hovered window rect in IDLE mode
        private bool has_hover_rect = false;
        private DetectedRect hover_rect = { 0.0, 0.0, 0.0, 0.0, false };

        // Pointer & drag interaction tracking
        private double mouse_x = 0.0;
        private double mouse_y = 0.0;
        private double drag_start_x = 0.0;
        private double drag_start_y = 0.0;
        private double orig_x1 = 0.0;
        private double orig_y1 = 0.0;
        private double orig_x2 = 0.0;
        private double orig_y2 = 0.0;
        private ResizeHandle active_handle = ResizeHandle.NONE;
        private ResizeHandle hovered_handle = ResizeHandle.NONE;

        // Double-click detection inside selection
        private int64 last_click_us = 0;
        private double last_click_x = 0.0;
        private double last_click_y = 0.0;

        public signal void closed ();

        public bool is_active {
            get { return active; }
        }

        public OverlaySession (Gala.WindowManager wm, bool dark_mode, PantheonPlus.AccentPalette? accent = null) {
            this.wm = wm;
            this.dark_mode = dark_mode;
            if (accent != null) {
                this.accent = accent;
            }
            this.capture = new CaptureManager ();
            this.detector = new WindowDetector ();
            this.backdrop_actors = new GenericArray<Clutter.Actor> ();

            reactive = true;
            clip_to_allocation = false;

#if HAS_MUTTER14
            Clutter.Color scrim_col = { 0, 0, 0, 102 }; // rgba(0, 0, 0, 0.40)
#else
            Cogl.Color scrim_col = { 0, 0, 0, 102 }; // rgba(0, 0, 0, 0.40)
#endif
            scrim_top = make_quad (scrim_col);
            scrim_bottom = make_quad (scrim_col);
            scrim_left = make_quad (scrim_col);
            scrim_right = make_quad (scrim_col);

#if HAS_MUTTER14
            Clutter.Color border_col = {
                (uint8) ((this.accent.c500 >> 16) & 0xff),
                (uint8) ((this.accent.c500 >> 8) & 0xff),
                (uint8) (this.accent.c500 & 0xff),
                255
            };
#else
            Cogl.Color border_col = {
                (uint8) ((this.accent.c500 >> 16) & 0xff),
                (uint8) ((this.accent.c500 >> 8) & 0xff),
                (uint8) (this.accent.c500 & 0xff),
                255
            };
#endif
            border_top = make_quad (border_col);
            border_bottom = make_quad (border_col);
            border_left = make_quad (border_col);
            border_right = make_quad (border_col);

            handles = new HandleDotActor[8];
            for (int i = 0; i < 8; i++) {
                handles[i] = new HandleDotActor ();
                handles[i].accent = this.accent;
            }

            dim_badge = new DimBadgeActor ();
            loupe = new LoupeActor ();
            loupe.accent = this.accent;
            toolbar = new ToolbarActor ();
            toolbar.dark_mode = dark_mode;
            toolbar.accent = this.accent;
            vignette = new VignettePulseActor ();
            vignette.accent = this.accent;
            vignette.finished.connect (() => {
                close ();
            });
        }

#if HAS_MUTTER14
        private static Clutter.Actor make_quad (Clutter.Color col) {
#else
        private static Clutter.Actor make_quad (Cogl.Color col) {
#endif
            var a = new Clutter.Actor ();
            a.background_color = col;
            a.reactive = false;
            a.visible = false;
            return a;
        }

        public void set_dark_mode (bool dark) {
            dark_mode = dark;
            if (toolbar != null) {
                toolbar.dark_mode = dark;
                if (toolbar.visible) {
                    toolbar.redraw ();
                }
            }
        }

        public void set_accent (PantheonPlus.AccentPalette pal) {
            accent = pal;
            for (int i = 0; i < handles.length; i++) {
                if (handles[i] != null) {
                    handles[i].accent = pal;
                    if (handles[i].visible) {
                        handles[i].redraw ();
                    }
                }
            }
            if (loupe != null) {
                loupe.accent = pal;
                if (loupe.visible) {
                    loupe.redraw ();
                }
            }
            if (toolbar != null) {
                toolbar.accent = pal;
                if (toolbar.visible) {
                    toolbar.redraw ();
                }
            }
            if (vignette != null) {
                vignette.accent = pal;
            }
        }

        /**
         * Freeze all monitors on GPU, stack at very top of wm.ui_group, and acquire system modal grab.
         */
        public bool start () {
            if (active) {
                return true;
            }

            if (!capture.freeze_all (wm)) {
                warning ("gala-snip: failed to capture stage monitors");
                return false;
            }

            detector.snapshot (wm, capture);

            set_position ((float) capture.stage_x, (float) capture.stage_y);
            set_size ((float) capture.stage_w, (float) capture.stage_h);

            // 1. Add frozen per-monitor GPU backdrop actors (1:1 physical pixels, NEAREST filter)
            for (int i = 0; i < capture.monitors.length; i++) {
                unowned MonitorCapture m = capture.monitors[i];
                var bg = new Clutter.Actor ();
                bg.reactive = false;
                bg.set_position ((float) (m.geom.x - capture.stage_x), (float) (m.geom.y - capture.stage_y));
                bg.set_size ((float) m.geom.width, (float) m.geom.height);
                bg.set_content_scaling_filters (Clutter.ScalingFilter.NEAREST, Clutter.ScalingFilter.NEAREST);
                bg.content = m.content;
                add_child (bg);
                backdrop_actors.add (bg);
            }

            // 2. Add scrims, borders, handles, widgets, vignette in strict Z-order
            add_child (scrim_top);
            add_child (scrim_bottom);
            add_child (scrim_left);
            add_child (scrim_right);

            add_child (border_top);
            add_child (border_bottom);
            add_child (border_left);
            add_child (border_right);

            for (int i = 0; i < 8; i++) {
                add_child (handles[i]);
            }

            add_child (dim_badge);
            add_child (toolbar);
            add_child (loupe);
            add_child (vignette);

            // 3. Place at VERY TOP of wm.ui_group (above all windows, Wingpanel, Dock, notifications)
            wm.ui_group.add_child (this);
            wm.ui_group.set_child_above_sibling (this, null);
            if (wm.ui_group.get_parent () == wm.stage) {
                wm.stage.set_child_above_sibling (wm.ui_group, null);
            }

            ui_child_added_id = wm.ui_group.child_added.connect ((child) => {
                if (active && child != this && get_parent () == wm.ui_group) {
                    wm.ui_group.set_child_above_sibling (this, null);
                }
            });

            // 4. Acquire Gala modal grab so NO other window or WM shortcut can cover or steal input
            modal_proxy = wm.push_modal (this, true);
            if (modal_proxy == null) {
                warning ("gala-snip: wm.push_modal returned null; aborting cleanly");
                active = true;
                close ();
                return false;
            }
            modal_proxy.allow_actions (Gala.ModalActions.NONE);
            wm.stage.set_key_focus (this);

            active = true;
            state = SessionState.IDLE;
            has_sel = false;
            apply_cursor (SnipCursor.CROSSHAIR);

            // 5. Read current pointer immediately so smart window hover appears at frame 0
            Graphene.Point ptr;
            Clutter.ModifierType mods;
#if HAS_MUTTER48
            wm.get_display ().get_context ().get_backend ().get_cursor_tracker ().get_pointer (out ptr, out mods);
#else
            wm.get_display ().get_cursor_tracker ().get_pointer (out ptr, out mods);
#endif
            mouse_x = (double) ptr.x;
            mouse_y = (double) ptr.y;

            update_idle_hover (mouse_x, mouse_y);
            sync_visuals ();

            // 6. Lazily warm up CPU pixel buffer on next idle tick so loupe appears right after frame 0
            warmup_idle_id = Idle.add (() => {
                warmup_idle_id = 0;
                if (!active) {
                    return Source.REMOVE;
                }
                unowned MonitorCapture? m = capture.find_monitor_at (mouse_x, mouse_y);
                if (m != null) {
                    m.ensure_pixels ();
                }
                if (state == SessionState.IDLE) {
                    update_loupe ();
                }
                return Source.REMOVE;
            });

            return true;
        }

        /**
         * Guaranteed safe, idempotent teardown: always pops modal, restores desktop, frees VRAM/RAM.
         */
        public void close () {
            if (!active) {
                return;
            }
            active = false;

            if (warmup_idle_id != 0) {
                Source.remove (warmup_idle_id);
                warmup_idle_id = 0;
            }

            if (vignette != null) {
                vignette.stop ();
            }

            if (ui_child_added_id != 0) {
                if (SignalHandler.is_connected (wm.ui_group, ui_child_added_id)) {
                    wm.ui_group.disconnect (ui_child_added_id);
                }
                ui_child_added_id = 0;
            }

            if (modal_proxy != null) {
                if (wm.modal_proxy_valid (modal_proxy)) {
                    wm.pop_modal (modal_proxy);
                }
                modal_proxy = null;
            }

            apply_cursor (SnipCursor.DEFAULT);

            detector.clear ();
            backdrop_actors.remove_range (0, backdrop_actors.length);
            capture.release ();

            unowned Clutter.Actor? parent = get_parent ();
            if (parent != null) {
                parent.remove_child (this);
            }
            destroy ();
            closed ();
        }

        // Convert stage coordinates to this actor's local coordinate space
        private float lx (double stage_x) {
            return (float) (stage_x - (double) capture.stage_x);
        }

        private float ly (double stage_y) {
            return (float) (stage_y - (double) capture.stage_y);
        }

        private void get_monitor_info (double sx, double sy, out Mtk.Rectangle mon_geom, out float scale) {
            unowned MonitorCapture? m = capture.find_monitor_at (sx, sy);
            if (m != null) {
                mon_geom = m.geom;
                scale = m.scale;
            } else {
                mon_geom = { capture.stage_x, capture.stage_y, capture.stage_w, capture.stage_h };
                scale = 1.0f;
            }
        }

        private void update_idle_hover (double sx, double sy) {
            DetectedRect r;
            if (detector.hit_test (sx, sy, out r)) {
                has_hover_rect = true;
                hover_rect = r;
            } else {
                has_hover_rect = false;
            }
        }

        private void get_active_rect (out bool valid, out double x1, out double y1, out double x2, out double y2) {
            if (has_sel) {
                valid = true;
                x1 = Math.fmin (sel_x1, sel_x2);
                y1 = Math.fmin (sel_y1, sel_y2);
                x2 = Math.fmax (sel_x1, sel_x2);
                y2 = Math.fmax (sel_y1, sel_y2);
                return;
            }
            if (state == SessionState.IDLE && has_hover_rect) {
                valid = true;
                x1 = hover_rect.x1;
                y1 = hover_rect.y1;
                x2 = hover_rect.x2;
                y2 = hover_rect.y2;
                return;
            }
            valid = false;
            x1 = y1 = x2 = y2 = 0.0;
        }

        private void normalize_selection () {
            double x1 = Math.fmin (sel_x1, sel_x2);
            double y1 = Math.fmin (sel_y1, sel_y2);
            double x2 = Math.fmax (sel_x1, sel_x2);
            double y2 = Math.fmax (sel_y1, sel_y2);
            sel_x1 = x1.clamp ((double) capture.stage_x, (double) (capture.stage_x + capture.stage_w));
            sel_y1 = y1.clamp ((double) capture.stage_y, (double) (capture.stage_y + capture.stage_h));
            sel_x2 = x2.clamp ((double) capture.stage_x, (double) (capture.stage_x + capture.stage_w));
            sel_y2 = y2.clamp ((double) capture.stage_y, (double) (capture.stage_y + capture.stage_h));
        }

        private void sync_visuals () {
            bool valid;
            double x1, y1, x2, y2;
            get_active_rect (out valid, out x1, out y1, out x2, out y2);

            double st_x1 = (double) capture.stage_x;
            double st_y1 = (double) capture.stage_y;
            double st_w = (double) capture.stage_w;
            double st_h = (double) capture.stage_h;
            double st_x2 = st_x1 + st_w;
            double st_y2 = st_y1 + st_h;

            if (!valid || (x2 - x1 < 1.0 && y2 - y1 < 1.0)) {
                // Full-stage dimmed scrim
                scrim_top.set_position (0.0f, 0.0f);
                scrim_top.set_size ((float) st_w, (float) st_h);
                scrim_top.visible = true;
                scrim_bottom.visible = false;
                scrim_left.visible = false;
                scrim_right.visible = false;

                border_top.visible = false;
                border_bottom.visible = false;
                border_left.visible = false;
                border_right.visible = false;
                for (int i = 0; i < 8; i++) {
                    handles[i].visible = false;
                }
                dim_badge.visible = false;
                toolbar.visible = false;
                update_loupe ();
                return;
            }

            // 1. Position 4 GPU scrim quads around the crisp cutout
            double top_h = Math.fmax (0.0, y1 - st_y1);
            scrim_top.set_position (0.0f, 0.0f);
            scrim_top.set_size ((float) st_w, (float) top_h);
            scrim_top.visible = (top_h > 0.5);

            double bot_h = Math.fmax (0.0, st_y2 - y2);
            scrim_bottom.set_position (0.0f, ly (y2));
            scrim_bottom.set_size ((float) st_w, (float) bot_h);
            scrim_bottom.visible = (bot_h > 0.5);

            double mid_h = Math.fmax (0.0, y2 - y1);
            double left_w = Math.fmax (0.0, x1 - st_x1);
            scrim_left.set_position (0.0f, ly (y1));
            scrim_left.set_size ((float) left_w, (float) mid_h);
            scrim_left.visible = (left_w > 0.5 && mid_h > 0.5);

            double right_w = Math.fmax (0.0, st_x2 - x2);
            scrim_right.set_position (lx (x2), ly (y1));
            scrim_right.set_size ((float) right_w, (float) mid_h);
            scrim_right.visible = (right_w > 0.5 && mid_h > 0.5);

            // 2. Crisp selection border strips (accent 500 for active, accent 300 for hover preview)
            bool is_hover_preview = (!has_sel && state == SessionState.IDLE);
            uint32 border_hex = is_hover_preview ? accent.c300 : accent.c500;
            uint8 br = (uint8) ((border_hex >> 16) & 0xff);
            uint8 bg = (uint8) ((border_hex >> 8) & 0xff);
            uint8 bb = (uint8) (border_hex & 0xff);
#if HAS_MUTTER14
            Clutter.Color bcol = Clutter.Color () { red = br, green = bg, blue = bb, alpha = 255 };
#else
            Cogl.Color bcol = Cogl.Color () { red = br, green = bg, blue = bb, alpha = 255 };
#endif
            float bw = is_hover_preview ? 2.0f : 1.5f;

            border_top.background_color = bcol;
            border_bottom.background_color = bcol;
            border_left.background_color = bcol;
            border_right.background_color = bcol;

            double rw = Math.fmax (1.0, x2 - x1);
            double rh = Math.fmax (1.0, y2 - y1);

            border_top.set_position (lx (x1), ly (y1));
            border_top.set_size ((float) rw, bw);
            border_top.visible = true;

            border_bottom.set_position (lx (x1), ly (y2) - bw);
            border_bottom.set_size ((float) rw, bw);
            border_bottom.visible = true;

            border_left.set_position (lx (x1), ly (y1));
            border_left.set_size (bw, (float) rh);
            border_left.visible = true;

            border_right.set_position (lx (x2) - bw, ly (y1));
            border_right.set_size (bw, (float) rh);
            border_right.visible = true;

            // 3. 8 resize handles (shown only when SELECTED / RESIZING / MOVING)
            // Compute each handle's monitor & scale from its own (hx, hy) so
            // selections spanning mixed-DPI monitors stay crisp on every output.
            bool show_handles = has_sel && state != SessionState.FLASHING && rw >= 16.0 && rh >= 16.0;
            if (show_handles) {
                double mx = (x1 + x2) * 0.5;
                double my = (y1 + y2) * 0.5;
                double[] hx = { x1, mx, x2, x2, x2, mx, x1, x1 };
                double[] hy = { y1, y1, y1, my, y2, y2, y2, my };
                for (int i = 0; i < 8; i++) {
                    Mtk.Rectangle h_mon;
                    float h_scale;
                    get_monitor_info (hx[i], hy[i], out h_mon, out h_scale);
                    Mtk.Rectangle local_hmon = {
                        h_mon.x - capture.stage_x,
                        h_mon.y - capture.stage_y,
                        h_mon.width,
                        h_mon.height
                    };
                    handles[i].set_highlighted ((int) hovered_handle == i || (int) active_handle == i, h_scale);
                    handles[i].center_at (hx[i] - (double) capture.stage_x, hy[i] - (double) capture.stage_y, local_hmon, h_scale);
                    handles[i].visible = true;
                }
            } else {
                for (int i = 0; i < 8; i++) {
                    handles[i].visible = false;
                }
            }

            // 4. Floating dimension badge (physical pixels!)
            if (state != SessionState.FLASHING) {
                int pw, ph;
                capture.compute_physical_size (x1, y1, x2, y2, out pw, out ph);
                Mtk.Rectangle badge_mon;
                float badge_scale;
                get_monitor_info (x1, y1, out badge_mon, out badge_scale);
                Mtk.Rectangle local_bmon = {
                    badge_mon.x - capture.stage_x,
                    badge_mon.y - capture.stage_y,
                    badge_mon.width,
                    badge_mon.height
                };
                dim_badge.update_badge (pw, ph, x1 - (double) capture.stage_x, y1 - (double) capture.stage_y, local_bmon, badge_scale);
            } else {
                dim_badge.visible = false;
            }

            // 5. Floating elementary OS 8 action toolbar (only in SELECTED state)
            if (state == SessionState.SELECTED && has_sel) {
                Mtk.Rectangle tb_mon;
                float tb_scale;
                get_monitor_info (Math.fmax (x1, x2 - 1.0), Math.fmax (y1, y2 - 1.0), out tb_mon, out tb_scale);
                Mtk.Rectangle local_tmon = {
                    tb_mon.x - capture.stage_x,
                    tb_mon.y - capture.stage_y,
                    tb_mon.width,
                    tb_mon.height
                };
                toolbar.show_for_selection (
                    x1 - (double) capture.stage_x,
                    y1 - (double) capture.stage_y,
                    x2 - (double) capture.stage_x,
                    y2 - (double) capture.stage_y,
                    local_tmon,
                    tb_scale
                );
            } else {
                toolbar.visible = false;
                toolbar.clear_hover ();
            }

            // 6. Cursor magnifier loupe
            update_loupe ();
        }

        private void update_loupe () {
            bool show_loupe = (state == SessionState.IDLE || state == SessionState.DRAGGING_NEW || state == SessionState.RESIZING);
            if (!show_loupe) {
                loupe.visible = false;
                return;
            }
            Mtk.Rectangle ptr_mon;
            float ptr_scale;
            get_monitor_info (mouse_x, mouse_y, out ptr_mon, out ptr_scale);
            Mtk.Rectangle local_pmon = {
                ptr_mon.x - capture.stage_x,
                ptr_mon.y - capture.stage_y,
                ptr_mon.width,
                ptr_mon.height
            };
            loupe.update_at (
                mouse_x,
                mouse_y,
                mouse_x - (double) capture.stage_x,
                mouse_y - (double) capture.stage_y,
                capture,
                local_pmon,
                ptr_scale
            );
        }

        private ResizeHandle hit_test_handles (double sx, double sy) {
            if (!has_sel || state != SessionState.SELECTED) {
                return ResizeHandle.NONE;
            }
            double x1 = Math.fmin (sel_x1, sel_x2);
            double y1 = Math.fmin (sel_y1, sel_y2);
            double x2 = Math.fmax (sel_x1, sel_x2);
            double y2 = Math.fmax (sel_y1, sel_y2);
            double mx = (x1 + x2) * 0.5;
            double my = (y1 + y2) * 0.5;

            const double HIT_R = 9.0;
            double[] hx = { x1, mx, x2, x2, x2, mx, x1, x1 };
            double[] hy = { y1, y1, y1, my, y2, y2, y2, my };

            for (int i = 0; i < 8; i++) {
                if (Math.fabs (sx - hx[i]) <= HIT_R && Math.fabs (sy - hy[i]) <= HIT_R) {
                    return (ResizeHandle) i;
                }
            }

            // Also allow grabbing selection edges directly (within 5px)
            const double EDGE_R = 5.0;
            if (sx >= x1 - EDGE_R && sx <= x2 + EDGE_R && sy >= y1 - EDGE_R && sy <= y2 + EDGE_R) {
                bool near_l = Math.fabs (sx - x1) <= EDGE_R;
                bool near_r = Math.fabs (sx - x2) <= EDGE_R;
                bool near_t = Math.fabs (sy - y1) <= EDGE_R;
                bool near_b = Math.fabs (sy - y2) <= EDGE_R;
                if (near_t && near_l) return ResizeHandle.NW;
                if (near_t && near_r) return ResizeHandle.NE;
                if (near_b && near_r) return ResizeHandle.SE;
                if (near_b && near_l) return ResizeHandle.SW;
                if (near_t) return ResizeHandle.N;
                if (near_b) return ResizeHandle.S;
                if (near_l) return ResizeHandle.W;
                if (near_r) return ResizeHandle.E;
            }

            return ResizeHandle.NONE;
        }

        private bool point_inside_selection (double sx, double sy) {
            if (!has_sel) {
                return false;
            }
            double x1 = Math.fmin (sel_x1, sel_x2);
            double y1 = Math.fmin (sel_y1, sel_y2);
            double x2 = Math.fmax (sel_x1, sel_x2);
            double y2 = Math.fmax (sel_y1, sel_y2);
            return sx >= x1 && sx <= x2 && sy >= y1 && sy <= y2;
        }

        private enum SnipCursor {
            DEFAULT,
            CROSSHAIR,
            POINTER,
            MOVE,
            GRABBING,
            NW_RESIZE,
            N_RESIZE,
            NE_RESIZE,
            E_RESIZE,
            SE_RESIZE,
            S_RESIZE,
            SW_RESIZE,
            W_RESIZE
        }

        private void apply_cursor (SnipCursor cursor) {
#if HAS_MUTTER14
            Meta.Cursor mc;
            switch (cursor) {
                case SnipCursor.CROSSHAIR: mc = Meta.Cursor.CROSSHAIR; break;
                case SnipCursor.POINTER:   mc = Meta.Cursor.POINTING_HAND; break;
                case SnipCursor.MOVE:      mc = Meta.Cursor.MOVE_OR_RESIZE_WINDOW; break;
                case SnipCursor.GRABBING:  mc = Meta.Cursor.DND_IN_DRAG; break;
                case SnipCursor.NW_RESIZE: mc = Meta.Cursor.NW_RESIZE; break;
                case SnipCursor.N_RESIZE:  mc = Meta.Cursor.NORTH_RESIZE; break;
                case SnipCursor.NE_RESIZE: mc = Meta.Cursor.NE_RESIZE; break;
                case SnipCursor.E_RESIZE:  mc = Meta.Cursor.EAST_RESIZE; break;
                case SnipCursor.SE_RESIZE: mc = Meta.Cursor.SE_RESIZE; break;
                case SnipCursor.S_RESIZE:  mc = Meta.Cursor.SOUTH_RESIZE; break;
                case SnipCursor.SW_RESIZE: mc = Meta.Cursor.SW_RESIZE; break;
                case SnipCursor.W_RESIZE:  mc = Meta.Cursor.WEST_RESIZE; break;
                default:                   mc = Meta.Cursor.DEFAULT; break;
            }
            wm.get_display ().set_cursor (mc);
#else
            Clutter.CursorType ct;
            switch (cursor) {
                case SnipCursor.CROSSHAIR: ct = Clutter.CursorType.CROSSHAIR; break;
                case SnipCursor.POINTER:   ct = Clutter.CursorType.POINTER; break;
                case SnipCursor.MOVE:      ct = Clutter.CursorType.MOVE; break;
                case SnipCursor.GRABBING:  ct = Clutter.CursorType.GRABBING; break;
                case SnipCursor.NW_RESIZE: ct = Clutter.CursorType.NW_RESIZE; break;
                case SnipCursor.N_RESIZE:  ct = Clutter.CursorType.N_RESIZE; break;
                case SnipCursor.NE_RESIZE: ct = Clutter.CursorType.NE_RESIZE; break;
                case SnipCursor.E_RESIZE:  ct = Clutter.CursorType.E_RESIZE; break;
                case SnipCursor.SE_RESIZE: ct = Clutter.CursorType.SE_RESIZE; break;
                case SnipCursor.S_RESIZE:  ct = Clutter.CursorType.S_RESIZE; break;
                case SnipCursor.SW_RESIZE: ct = Clutter.CursorType.SW_RESIZE; break;
                case SnipCursor.W_RESIZE:  ct = Clutter.CursorType.W_RESIZE; break;
                default:                   ct = Clutter.CursorType.DEFAULT; break;
            }
            set_cursor_type (ct);
#endif
        }

        private static SnipCursor cursor_for_handle (ResizeHandle h) {
            switch (h) {
                case ResizeHandle.NW: return SnipCursor.NW_RESIZE;
                case ResizeHandle.N:  return SnipCursor.N_RESIZE;
                case ResizeHandle.NE: return SnipCursor.NE_RESIZE;
                case ResizeHandle.E:  return SnipCursor.E_RESIZE;
                case ResizeHandle.SE: return SnipCursor.SE_RESIZE;
                case ResizeHandle.S:  return SnipCursor.S_RESIZE;
                case ResizeHandle.SW: return SnipCursor.SW_RESIZE;
                case ResizeHandle.W:  return SnipCursor.W_RESIZE;
                default:              return SnipCursor.CROSSHAIR;
            }
        }

        private void update_cursor_for_hover (double sx, double sy) {
            if (state == SessionState.FLASHING) {
                apply_cursor (SnipCursor.DEFAULT);
                return;
            }
            if (state == SessionState.SELECTED) {
                double local_sx = sx - (double) capture.stage_x;
                double local_sy = sy - (double) capture.stage_y;
                if (toolbar.contains_stage_card (local_sx, local_sy)) {
                    var act = toolbar.hit_test_stage (local_sx, local_sy);
                    apply_cursor (act != ToolbarAction.NONE ? SnipCursor.POINTER : SnipCursor.DEFAULT);
                    return;
                }
                var h = hit_test_handles (sx, sy);
                if (h != ResizeHandle.NONE) {
                    apply_cursor (cursor_for_handle (h));
                    return;
                }
                if (point_inside_selection (sx, sy)) {
                    apply_cursor (SnipCursor.MOVE);
                    return;
                }
            }
            apply_cursor (SnipCursor.CROSSHAIR);
        }

        // ---- Action Executors ----

        private void trigger_action (ToolbarAction act) {
            if (!active || state == SessionState.FLASHING) {
                return;
            }
            switch (act) {
                case ToolbarAction.COPY:
                    execute_copy ();
                    break;
                case ToolbarAction.SAVE:
                    execute_save ();
                    break;
                case ToolbarAction.PIN:
                    execute_pin ();
                    break;
                case ToolbarAction.EDIT:
                    execute_edit ();
                    break;
                case ToolbarAction.CANCEL:
                    close ();
                    break;
                default:
                    break;
            }
        }

        private uint8[]? capture_active_png (out double x1, out double y1, out double x2, out double y2, out int pw, out int ph) {
            bool valid;
            get_active_rect (out valid, out x1, out y1, out x2, out y2);
            pw = 0;
            ph = 0;
            if (!valid || x2 - x1 < 2.0 || y2 - y1 < 2.0) {
                return null;
            }
            return capture.export_crop_png (x1, y1, x2, y2, out pw, out ph);
        }

        private void play_vignette_and_close (double x1, double y1, double x2, double y2) {
            state = SessionState.FLASHING;
            toolbar.visible = false;
            loupe.visible = false;
            dim_badge.visible = false;
            for (int i = 0; i < 8; i++) {
                handles[i].visible = false;
            }
            apply_cursor (SnipCursor.DEFAULT);

            Mtk.Rectangle mon;
            float sc;
            get_monitor_info ((x1 + x2) * 0.5, (y1 + y2) * 0.5, out mon, out sc);
            Mtk.Rectangle local_mon = {
                mon.x - capture.stage_x,
                mon.y - capture.stage_y,
                mon.width,
                mon.height
            };
            vignette.play (
                x1 - (double) capture.stage_x,
                y1 - (double) capture.stage_y,
                x2 - (double) capture.stage_x,
                y2 - (double) capture.stage_y,
                local_mon,
                sc
            );
        }

        private void execute_copy () {
            double x1, y1, x2, y2;
            int pw, ph;
            uint8[]? png = capture_active_png (out x1, out y1, out x2, out y2, out pw, out ph);
            if (png == null) {
                close ();
                return;
            }
            Actions.copy_png_to_clipboard (wm, png);
            play_vignette_and_close (x1, y1, x2, y2);
        }

        private void execute_save () {
            double x1, y1, x2, y2;
            int pw, ph;
            uint8[]? png = capture_active_png (out x1, out y1, out x2, out y2, out pw, out ph);
            if (png == null) {
                close ();
                return;
            }
            string? saved_path = Actions.save_png_to_pictures (png);
            Actions.copy_png_to_clipboard (wm, png);
            if (saved_path != null) {
                Actions.notify ("截图已保存并复制", saved_path);
            } else {
                Actions.notify ("截图已复制到剪贴板", "保存到磁盘失败");
            }
            play_vignette_and_close (x1, y1, x2, y2);
        }

        private void execute_pin () {
            double x1, y1, x2, y2;
            int pw, ph;
            uint8[]? png = capture_active_png (out x1, out y1, out x2, out y2, out pw, out ph);
            if (png == null) {
                close ();
                return;
            }
            int logical_w = int.max (48, (int) Math.round (x2 - x1));
            int logical_h = int.max (48, (int) Math.round (y2 - y1));
            close ();
            Actions.launch_pin (png, logical_w, logical_h);
        }

        private void execute_edit () {
            double x1, y1, x2, y2;
            int pw, ph;
            uint8[]? png = capture_active_png (out x1, out y1, out x2, out y2, out pw, out ph);
            if (png == null) {
                close ();
                return;
            }
            close ();
            Actions.launch_satty (png);
        }

        private void execute_copy_hex_color () {
            uint8 r, g, b;
            int px, py;
            if (!capture.sample_stage_pixel (mouse_x, mouse_y, out r, out g, out b, out px, out py)) {
                return;
            }
            string hex = "#%02X%02X%02X".printf (r, g, b);
            Actions.copy_text_to_clipboard (wm, hex);
            Actions.notify ("已复制颜色值", hex);
            close ();
        }

        // ---- Clutter Event Handlers ----

        public override bool motion_event (Clutter.Event event) {
            if (!active || state == SessionState.FLASHING) {
                return Clutter.EVENT_STOP;
            }

            float fx, fy;
            event.get_coords (out fx, out fy);
            mouse_x = (double) fx;
            mouse_y = (double) fy;

            switch (state) {
                case SessionState.IDLE:
                    update_idle_hover (mouse_x, mouse_y);
                    sync_visuals ();
                    break;

                case SessionState.DRAGGING_NEW:
                    sel_x1 = drag_start_x;
                    sel_y1 = drag_start_y;
                    sel_x2 = mouse_x.clamp ((double) capture.stage_x, (double) (capture.stage_x + capture.stage_w));
                    sel_y2 = mouse_y.clamp ((double) capture.stage_y, (double) (capture.stage_y + capture.stage_h));
                    has_sel = true;
                    sync_visuals ();
                    break;

                case SessionState.MOVING: {
                    double dx = mouse_x - drag_start_x;
                    double dy = mouse_y - drag_start_y;
                    double rw = orig_x2 - orig_x1;
                    double rh = orig_y2 - orig_y1;
                    double nx1 = (orig_x1 + dx).clamp ((double) capture.stage_x, (double) (capture.stage_x + capture.stage_w) - rw);
                    double ny1 = (orig_y1 + dy).clamp ((double) capture.stage_y, (double) (capture.stage_y + capture.stage_h) - rh);
                    sel_x1 = nx1;
                    sel_y1 = ny1;
                    sel_x2 = nx1 + rw;
                    sel_y2 = ny1 + rh;
                    sync_visuals ();
                    break;
                }

                case SessionState.RESIZING: {
                    double cx = mouse_x.clamp ((double) capture.stage_x, (double) (capture.stage_x + capture.stage_w));
                    double cy = mouse_y.clamp ((double) capture.stage_y, (double) (capture.stage_y + capture.stage_h));
                    double nx1 = orig_x1;
                    double ny1 = orig_y1;
                    double nx2 = orig_x2;
                    double ny2 = orig_y2;

                    switch (active_handle) {
                        case ResizeHandle.NW: nx1 = cx; ny1 = cy; break;
                        case ResizeHandle.N:  ny1 = cy; break;
                        case ResizeHandle.NE: nx2 = cx; ny1 = cy; break;
                        case ResizeHandle.E:  nx2 = cx; break;
                        case ResizeHandle.SE: nx2 = cx; ny2 = cy; break;
                        case ResizeHandle.S:  ny2 = cy; break;
                        case ResizeHandle.SW: nx1 = cx; ny2 = cy; break;
                        case ResizeHandle.W:  nx1 = cx; break;
                        default: break;
                    }
                    sel_x1 = nx1;
                    sel_y1 = ny1;
                    sel_x2 = nx2;
                    sel_y2 = ny2;
                    sync_visuals ();
                    break;
                }

                case SessionState.SELECTED: {
                    double local_sx = mouse_x - (double) capture.stage_x;
                    double local_sy = mouse_y - (double) capture.stage_y;
                    toolbar.update_hover_stage (local_sx, local_sy);

                    var nh = hit_test_handles (mouse_x, mouse_y);
                    if (nh != hovered_handle) {
                        hovered_handle = nh;
                        sync_visuals ();
                    }
                    update_cursor_for_hover (mouse_x, mouse_y);
                    break;
                }

                default:
                    break;
            }

            return Clutter.EVENT_STOP;
        }

        public override bool button_press_event (Clutter.Event event) {
            if (!active || state == SessionState.FLASHING) {
                return Clutter.EVENT_STOP;
            }

            float fx, fy;
            event.get_coords (out fx, out fy);
            mouse_x = (double) fx;
            mouse_y = (double) fy;
            uint32 button = event.get_button ();

            // Right-click: Snipaste behavior (reset selection first; second right-click cancels)
            if (button == Clutter.Button.SECONDARY) {
                if (state == SessionState.SELECTED || has_sel) {
                    has_sel = false;
                    state = SessionState.IDLE;
                    active_handle = ResizeHandle.NONE;
                    hovered_handle = ResizeHandle.NONE;
                    update_idle_hover (mouse_x, mouse_y);
                    apply_cursor (SnipCursor.CROSSHAIR);
                    sync_visuals ();
                } else {
                    close ();
                }
                return Clutter.EVENT_STOP;
            }

            if (button != Clutter.Button.PRIMARY) {
                return Clutter.EVENT_STOP;
            }

            if (state == SessionState.SELECTED) {
                // 1. Check toolbar click first
                double local_sx = mouse_x - (double) capture.stage_x;
                double local_sy = mouse_y - (double) capture.stage_y;
                var tb_act = toolbar.hit_test_stage (local_sx, local_sy);
                if (tb_act != ToolbarAction.NONE) {
                    trigger_action (tb_act);
                    return Clutter.EVENT_STOP;
                }
                if (toolbar.contains_stage_card (local_sx, local_sy)) {
                    return Clutter.EVENT_STOP;
                }

                // 2. Check resize handle / edge
                var h = hit_test_handles (mouse_x, mouse_y);
                if (h != ResizeHandle.NONE) {
                    normalize_selection ();
                    active_handle = h;
                    orig_x1 = sel_x1;
                    orig_y1 = sel_y1;
                    orig_x2 = sel_x2;
                    orig_y2 = sel_y2;
                    state = SessionState.RESIZING;
                    apply_cursor (cursor_for_handle (h));
                    sync_visuals ();
                    return Clutter.EVENT_STOP;
                }

                // 3. Check double-click or move inside selection
                if (point_inside_selection (mouse_x, mouse_y)) {
                    int64 now_us = GLib.get_monotonic_time ();
                    if (last_click_us > 0 &&
                        (now_us - last_click_us) <= 380000 &&
                        Math.fabs (mouse_x - last_click_x) <= 6.0 &&
                        Math.fabs (mouse_y - last_click_y) <= 6.0) {
                        last_click_us = 0;
                        execute_copy ();
                        return Clutter.EVENT_STOP;
                    }
                    last_click_us = now_us;
                    last_click_x = mouse_x;
                    last_click_y = mouse_y;

                    normalize_selection ();
                    orig_x1 = sel_x1;
                    orig_y1 = sel_y1;
                    orig_x2 = sel_x2;
                    orig_y2 = sel_y2;
                    drag_start_x = mouse_x;
                    drag_start_y = mouse_y;
                    state = SessionState.MOVING;
                    apply_cursor (SnipCursor.GRABBING);
                    sync_visuals ();
                    return Clutter.EVENT_STOP;
                }

                // 4. Click outside existing selection starts a new drag immediately
                has_sel = false;
                drag_start_x = mouse_x;
                drag_start_y = mouse_y;
                state = SessionState.DRAGGING_NEW;
                apply_cursor (SnipCursor.CROSSHAIR);
                sync_visuals ();
                return Clutter.EVENT_STOP;
            }

            if (state == SessionState.IDLE) {
                drag_start_x = mouse_x;
                drag_start_y = mouse_y;
                state = SessionState.DRAGGING_NEW;
                has_sel = false;
                sync_visuals ();
                return Clutter.EVENT_STOP;
            }

            return Clutter.EVENT_STOP;
        }

        public override bool button_release_event (Clutter.Event event) {
            if (!active || state == SessionState.FLASHING) {
                return Clutter.EVENT_STOP;
            }

            if (event.get_button () != Clutter.Button.PRIMARY) {
                return Clutter.EVENT_STOP;
            }

            float fx, fy;
            event.get_coords (out fx, out fy);
            mouse_x = (double) fx;
            mouse_y = (double) fy;

            if (state == SessionState.DRAGGING_NEW) {
                double dist = Math.hypot (mouse_x - drag_start_x, mouse_y - drag_start_y);
                if (dist < 4.0) {
                    // Single click: snap to auto-detected hovered window!
                    update_idle_hover (mouse_x, mouse_y);
                    if (has_hover_rect) {
                        sel_x1 = hover_rect.x1;
                        sel_y1 = hover_rect.y1;
                        sel_x2 = hover_rect.x2;
                        sel_y2 = hover_rect.y2;
                        has_sel = true;
                        state = SessionState.SELECTED;
                    } else {
                        has_sel = false;
                        state = SessionState.IDLE;
                    }
                } else {
                    sel_x1 = drag_start_x;
                    sel_y1 = drag_start_y;
                    sel_x2 = mouse_x;
                    sel_y2 = mouse_y;
                    normalize_selection ();
                    if (sel_x2 - sel_x1 >= 3.0 && sel_y2 - sel_y1 >= 3.0) {
                        has_sel = true;
                        state = SessionState.SELECTED;
                    } else {
                        has_sel = false;
                        state = SessionState.IDLE;
                    }
                }
                sync_visuals ();
                update_cursor_for_hover (mouse_x, mouse_y);
                return Clutter.EVENT_STOP;
            }

            if (state == SessionState.MOVING || state == SessionState.RESIZING) {
                normalize_selection ();
                if (sel_x2 - sel_x1 < 4.0) {
                    sel_x2 = Math.fmin ((double) (capture.stage_x + capture.stage_w), sel_x1 + 4.0);
                }
                if (sel_y2 - sel_y1 < 4.0) {
                    sel_y2 = Math.fmin ((double) (capture.stage_y + capture.stage_h), sel_y1 + 4.0);
                }
                active_handle = ResizeHandle.NONE;
                state = SessionState.SELECTED;
                sync_visuals ();
                update_cursor_for_hover (mouse_x, mouse_y);
                return Clutter.EVENT_STOP;
            }

            return Clutter.EVENT_STOP;
        }

        public override bool key_press_event (Clutter.Event event) {
            if (!active) {
                return Clutter.EVENT_STOP;
            }

            uint sym = event.get_key_symbol ();
            Clutter.ModifierType mods = event.get_state ();
            bool ctrl = (mods & Clutter.ModifierType.CONTROL_MASK) != 0;
            bool shift = (mods & Clutter.ModifierType.SHIFT_MASK) != 0;

            if (sym == Clutter.Key.Escape) {
                close ();
                return Clutter.EVENT_STOP;
            }

            if (state == SessionState.FLASHING) {
                return Clutter.EVENT_STOP;
            }

            // Enter / KP_Enter -> Copy selection (or hovered window)
            if (sym == Clutter.Key.Return || sym == Clutter.Key.KP_Enter) {
                execute_copy ();
                return Clutter.EVENT_STOP;
            }

            // Ctrl+C -> Copy image; plain C -> Copy #RRGGBB hex color under cursor
            if (sym == Clutter.Key.c || sym == Clutter.Key.C) {
                if (ctrl) {
                    execute_copy ();
                } else {
                    execute_copy_hex_color ();
                }
                return Clutter.EVENT_STOP;
            }

            // Ctrl+S (or plain S when SELECTED) -> Save PNG + copy
            if (sym == Clutter.Key.s || sym == Clutter.Key.S) {
                if (ctrl || state == SessionState.SELECTED) {
                    execute_save ();
                }
                return Clutter.EVENT_STOP;
            }

            // F3 or T -> Pin to screen
            if (sym == Clutter.Key.F3 || sym == Clutter.Key.t || sym == Clutter.Key.T) {
                execute_pin ();
                return Clutter.EVENT_STOP;
            }

            // E -> Annotate / Edit in Satty
            if (sym == Clutter.Key.e || sym == Clutter.Key.E) {
                execute_edit ();
                return Clutter.EVENT_STOP;
            }

            // Ctrl+A -> Select current monitor (or full multi-monitor desktop if already whole monitor)
            if (ctrl && (sym == Clutter.Key.a || sym == Clutter.Key.A)) {
                Mtk.Rectangle mon;
                float sc;
                get_monitor_info (mouse_x, mouse_y, out mon, out sc);
                bool already_mon = has_sel &&
                    Math.fabs (sel_x1 - (double) mon.x) < 1.0 &&
                    Math.fabs (sel_y1 - (double) mon.y) < 1.0 &&
                    Math.fabs (sel_x2 - (double) (mon.x + mon.width)) < 1.0 &&
                    Math.fabs (sel_y2 - (double) (mon.y + mon.height)) < 1.0;

                if (already_mon) {
                    sel_x1 = (double) capture.stage_x;
                    sel_y1 = (double) capture.stage_y;
                    sel_x2 = (double) (capture.stage_x + capture.stage_w);
                    sel_y2 = (double) (capture.stage_y + capture.stage_h);
                } else {
                    sel_x1 = (double) mon.x;
                    sel_y1 = (double) mon.y;
                    sel_x2 = (double) (mon.x + mon.width);
                    sel_y2 = (double) (mon.y + mon.height);
                }
                has_sel = true;
                state = SessionState.SELECTED;
                sync_visuals ();
                return Clutter.EVENT_STOP;
            }

            // Arrow keys -> fine nudge selection (1px, or 10px with Shift)
            if (state == SessionState.SELECTED && has_sel) {
                double step = shift ? 10.0 : 1.0;
                double dx = 0.0;
                double dy = 0.0;
                if (sym == Clutter.Key.Left) dx = -step;
                else if (sym == Clutter.Key.Right) dx = step;
                else if (sym == Clutter.Key.Up) dy = -step;
                else if (sym == Clutter.Key.Down) dy = step;

                if (dx != 0.0 || dy != 0.0) {
                    normalize_selection ();
                    double rw = sel_x2 - sel_x1;
                    double rh = sel_y2 - sel_y1;
                    sel_x1 = (sel_x1 + dx).clamp ((double) capture.stage_x, (double) (capture.stage_x + capture.stage_w) - rw);
                    sel_y1 = (sel_y1 + dy).clamp ((double) capture.stage_y, (double) (capture.stage_y + capture.stage_h) - rh);
                    sel_x2 = sel_x1 + rw;
                    sel_y2 = sel_y1 + rh;
                    sync_visuals ();
                    return Clutter.EVENT_STOP;
                }
            }

            return Clutter.EVENT_STOP;
        }

        public override bool key_release_event (Clutter.Event event) {
            return Clutter.EVENT_STOP;
        }

        public override bool scroll_event (Clutter.Event event) {
            return Clutter.EVENT_STOP;
        }

        public override bool touch_event (Clutter.Event event) {
            return Clutter.EVENT_STOP;
        }

        public override bool enter_event (Clutter.Event event) {
            return Clutter.EVENT_STOP;
        }

        public override bool leave_event (Clutter.Event event) {
            return Clutter.EVENT_STOP;
        }
    }
}
