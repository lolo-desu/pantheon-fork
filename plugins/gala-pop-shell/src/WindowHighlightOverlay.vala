/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure-line hollow window outline preview matching Gala's Alt+Tab
 * WindowSwitcherPreview (Scheme D + Wireframe 1) pixel-for-pixel.
 *
 * Layered directly below pantheon-launcher inside its window_group parent
 * (falling back to wm.ui_group above wm.window_group when no launcher actor
 * is present) so it traces the highlighted window cleanly over occluded
 * windows without ever drawing on top of the launcher card.
 */

namespace GalaPopShell {

    public class WindowHighlightOverlay : Clutter.Actor {
        // Exact Alt+Tab WindowSwitcherPreview Wireframe 1 parameters
        private const double DEFAULT_CORNER_RADIUS = 10.0;
        private const double GUARD_BORDER_WIDTH = 1.1;
        private const double MAIN_BORDER_WIDTH = 2.2;
        private const double INNER_BORDER_WIDTH = 1.0;
        private const double DASH_LENGTH = 7.0;
        private const double DASH_GAP = 5.0;
        private const uint TRANSITION_DURATION_MS = 90;
        private const uint8 FALLBACK_ACCENT_R = 0x36;
        private const uint8 FALLBACK_ACCENT_G = 0x89;
        private const uint8 FALLBACK_ACCENT_B = 0xe6;

        // Watchdog intervals to guarantee highlight can never leak or go stale
        private const uint LAUNCHER_WATCHDOG_MS = 1000;
        private const uint STANDALONE_WATCHDOG_MS = 15000;

        private class GhostOutlineActor : Gala.CanvasActor {
            public float monitor_scale { get; set; default = 1.0f; }
            public double corner_radius { get; set; default = DEFAULT_CORNER_RADIUS; }
            public bool square_corners { get; set; default = false; }
            public bool minimized_style { get; set; default = false; }

            private ulong color_scheme_id = 0;
            private ulong accent_color_id = 0;

            construct {
                reactive = false;

                unowned var style_manager = Gala.Drawing.StyleManager.get_instance ();
                color_scheme_id = style_manager.notify["prefers-color-scheme"].connect (() => content.invalidate ());
                accent_color_id = style_manager.notify["theme-accent-color"].connect (() => content.invalidate ());
            }

            public override void destroy () {
                unowned var style_manager = Gala.Drawing.StyleManager.get_instance ();
                if (color_scheme_id != 0) {
                    if (SignalHandler.is_connected (style_manager, color_scheme_id)) {
                        SignalHandler.disconnect (style_manager, color_scheme_id);
                    }
                    color_scheme_id = 0;
                }
                if (accent_color_id != 0) {
                    if (SignalHandler.is_connected (style_manager, accent_color_id)) {
                        SignalHandler.disconnect (style_manager, accent_color_id);
                    }
                    accent_color_id = 0;
                }

                base.destroy ();
            }

            protected override void draw (Cairo.Context ctx, int width, int height) {
                ctx.save ();
                ctx.set_operator (Cairo.Operator.CLEAR);
                ctx.paint ();
                ctx.restore ();

                if (width <= 0 || height <= 0) {
                    return;
                }

                unowned var style_manager = Gala.Drawing.StyleManager.get_instance ();
                var is_dark = style_manager.prefers_color_scheme == Gala.Drawing.StyleManager.ColorScheme.DARK;
                var accent = style_manager.theme_accent_color;

                double ar, ag, ab;
                if (accent.red == 0 && accent.green == 0 && accent.blue == 0) {
                    ar = FALLBACK_ACCENT_R / 255.0;
                    ag = FALLBACK_ACCENT_G / 255.0;
                    ab = FALLBACK_ACCENT_B / 255.0;
                } else {
                    ar = accent.red / 255.0;
                    ag = accent.green / 255.0;
                    ab = accent.blue / 255.0;
                }

                var scale = (double) monitor_scale;
                var max_radius = double.min (width, height) / 2.0;
                var outer_radius = square_corners
                    ? 0.0
                    : double.min (corner_radius * scale, max_radius);

                // Concentric pure-line double-rim stack (100% hollow interior, ZERO fill):
                //   1. Outer 1.1px dark contrast guard (keeps outline crisp over bright white windows)
                //   2. Main 2.2px rounded top-lit accent bevel stroke
                //   3. Inner 1.0px delicate white specular bevel edge
                var guard_w = GUARD_BORDER_WIDTH * scale;
                var guard_inset = guard_w / 2.0;
                var main_w = MAIN_BORDER_WIDTH * scale;
                var main_inset = 0.9 * scale + main_w / 2.0;
                var inner_w = INNER_BORDER_WIDTH * scale;
                var inner_inset = 3.1 * scale + inner_w / 2.0;

                var main_w_rect = double.max (0.0, width - main_inset * 2.0);
                var main_h_rect = double.max (0.0, height - main_inset * 2.0);
                var main_r = square_corners ? 0.0 : double.max (0.0, outer_radius - main_inset);
                var main_perim = compute_perimeter (main_w_rect, main_h_rect, main_r);

                ctx.save ();
                ctx.set_operator (Cairo.Operator.OVER);
                if (minimized_style) {
                    ctx.set_line_cap (Cairo.LineCap.ROUND);
                }

                // 1. Outer 1.1px dark contrast guard line
                if (width > guard_inset * 2.0 && height > guard_inset * 2.0) {
                    var gw = width - guard_inset * 2.0;
                    var gh = height - guard_inset * 2.0;
                    var gr = square_corners ? 0.0 : double.max (0.0, outer_radius - guard_inset);
                    add_shape_path (ctx, guard_inset, guard_inset, gw, gh, gr);
                    ctx.set_line_width (guard_w);
                    apply_phase_locked_dash (ctx, scale, gw, gh, gr, main_perim);
                    ctx.set_source_rgba (0.0, 0.04, 0.12, minimized_style ? 0.36 : 0.48);
                    ctx.stroke ();
                }

                // 2. Main 2.2px crisp rounded accent bevel stroke
                if (main_w_rect > 0.0 && main_h_rect > 0.0) {
                    add_shape_path (ctx, main_inset, main_inset, main_w_rect, main_h_rect, main_r);
                    var accent_grad = new Cairo.Pattern.linear (0.0, main_inset, 0.0, height - main_inset);
                    var main_alpha = minimized_style ? 0.92 : 0.98;
                    if (is_dark) {
                        accent_grad.add_color_stop_rgba (
                            0.0,
                            ar + (1.0 - ar) * 0.24,
                            ag + (1.0 - ag) * 0.24,
                            ab + (1.0 - ab) * 0.24,
                            main_alpha
                        );
                        accent_grad.add_color_stop_rgba (
                            1.0,
                            ar * 0.92,
                            ag * 0.94,
                            ab * 0.98,
                            main_alpha
                        );
                    } else {
                        accent_grad.add_color_stop_rgba (
                            0.0,
                            ar + (1.0 - ar) * 0.18,
                            ag + (1.0 - ag) * 0.18,
                            ab + (1.0 - ab) * 0.18,
                            main_alpha
                        );
                        accent_grad.add_color_stop_rgba (
                            1.0,
                            ar * 0.88,
                            ag * 0.91,
                            ab * 0.96,
                            main_alpha
                        );
                    }
                    ctx.set_line_width (main_w);
                    apply_phase_locked_dash (ctx, scale, main_w_rect, main_h_rect, main_r, main_perim);
                    ctx.set_source (accent_grad);
                    ctx.stroke ();
                }

                // 3. Inner 1.0px delicate white specular bevel line (interior stays 100% transparent)
                if (width > inner_inset * 2.0 && height > inner_inset * 2.0) {
                    var iw = width - inner_inset * 2.0;
                    var ih = height - inner_inset * 2.0;
                    var ir = square_corners ? 0.0 : double.max (0.0, outer_radius - inner_inset);
                    add_shape_path (ctx, inner_inset, inner_inset, iw, ih, ir);
                    var spec_grad = new Cairo.Pattern.linear (0.0, inner_inset, 0.0, height - inner_inset);
                    var min_factor = minimized_style ? 0.80 : 1.0;
                    if (is_dark) {
                        spec_grad.add_color_stop_rgba (0.0, 1.0, 1.0, 1.0, 0.74 * min_factor);
                        spec_grad.add_color_stop_rgba (0.5, 1.0, 1.0, 1.0, 0.46 * min_factor);
                        spec_grad.add_color_stop_rgba (1.0, 1.0, 1.0, 1.0, 0.28 * min_factor);
                    } else {
                        spec_grad.add_color_stop_rgba (0.0, 1.0, 1.0, 1.0, 0.84 * min_factor);
                        spec_grad.add_color_stop_rgba (0.5, 1.0, 1.0, 1.0, 0.58 * min_factor);
                        spec_grad.add_color_stop_rgba (1.0, 1.0, 1.0, 1.0, 0.36 * min_factor);
                    }
                    ctx.set_line_width (inner_w);
                    apply_phase_locked_dash (ctx, scale, iw, ih, ir, main_perim);
                    ctx.set_source (spec_grad);
                    ctx.stroke ();
                }

                if (minimized_style) {
                    ctx.set_dash ({}, 0.0);
                }

                ctx.restore ();
            }

            private void apply_phase_locked_dash (
                Cairo.Context ctx,
                double scale,
                double w,
                double h,
                double r,
                double reference_perim
            ) {
                if (!minimized_style) {
                    ctx.set_dash ({}, 0.0);
                    return;
                }

                var ratio = 1.0;
                if (reference_perim > 1.0) {
                    var ring_perim = compute_perimeter (w, h, r);
                    if (ring_perim > 1.0) {
                        ratio = ring_perim / reference_perim;
                    }
                }

                double[] dashes = { DASH_LENGTH * scale * ratio, DASH_GAP * scale * ratio };
                ctx.set_dash (dashes, 0.0);
            }

            private static double compute_perimeter (double w, double h, double r) {
                var clamped_r = double.min (r, double.min (w, h) / 2.0);
                return 2.0 * (w + h) - (8.0 - 2.0 * Math.PI) * clamped_r;
            }

            private static void add_shape_path (
                Cairo.Context ctx,
                double x,
                double y,
                double w,
                double h,
                double radius
            ) {
                if (radius <= 0.5) {
                    ctx.rectangle (x, y, w, h);
                } else {
                    Gala.Drawing.Utilities.cairo_rounded_rectangle (ctx, x, y, w, h, radius);
                }
            }
        }

        private unowned Gala.WindowManager? wm;
        private GhostOutlineActor ghost_actor;
        private Meta.Window? previewed_window = null;
        private Meta.Window? tracked_launcher = null;
        private bool launcher_had_focus = false;
        private int last_monitor = -1;

        private ulong unmanaging_id = 0;
        private ulong unmanaged_id = 0;
        private ulong position_changed_id = 0;
        private ulong size_changed_id = 0;
        private ulong minimized_id = 0;
        private ulong fullscreen_id = 0;
        private ulong max_h_id = 0;
        private ulong max_v_id = 0;

        private ulong launcher_unmanaging_id = 0;
        private ulong launcher_unmanaged_id = 0;
        private ulong focus_window_id = 0;
        private ulong active_ws_changed_id = 0;
        private uint watchdog_id = 0;
        private FileMonitor? radius_monitor = null;
        private string radius_conf_path = "";

        public WindowHighlightOverlay (Gala.WindowManager wm) {
            this.wm = wm;
        }

        construct {
            reactive = false;
            visible = false;

            ghost_actor = new GhostOutlineActor () {
                visible = false,
                opacity = 0
            };
            add_child (ghost_actor);

            radius_conf_path = PantheonPlus.SettingsConf.config_path ("gala-rounded-corners.conf");
            reload_corner_radius ();
            radius_monitor = PantheonPlus.SettingsConf.watch_file (radius_conf_path, reload_corner_radius, 150);
        }

        private void reload_corner_radius () {
            double r = PantheonPlus.SettingsConf.get_double (
                radius_conf_path,
                "radius",
                DEFAULT_CORNER_RADIUS,
                0.0,
                48.0
            );
            if (ghost_actor != null && Math.fabs (ghost_actor.corner_radius - r) > 0.01) {
                ghost_actor.corner_radius = r;
                if (visible && ghost_actor.visible) {
                    ghost_actor.content.invalidate ();
                }
            }
        }

        public override void destroy () {
            if (radius_monitor != null) {
                radius_monitor.cancel ();
                radius_monitor = null;
            }
            clear ();
            wm = null;
            base.destroy ();
        }

        public void show_window (Meta.Window? window) {
            if (wm == null || window == null || window.minimized || window.is_hidden ()) {
                clear ();
                return;
            }

            unowned Meta.Display display = wm.get_display ();
            unowned Meta.WorkspaceManager ws_mgr = display.get_workspace_manager ();
            unowned Meta.Workspace? active_ws = ws_mgr.get_active_workspace ();
            if (active_ws != null && !window.located_on_workspace (active_ws)) {
                clear ();
                return;
            }

            unowned Meta.Window? launcher_win = find_launcher_window (display);
            ensure_layer (launcher_win);
            attach_session_monitors (display, ws_mgr, launcher_win);

            if (window == previewed_window && visible) {
                update_geometry (false);
                return;
            }

            var was_visible = visible && ghost_actor.visible;
            var previous_monitor = last_monitor;

            disconnect_window_signals ();

            previewed_window = window;
            unmanaging_id = window.unmanaging.connect (on_window_closing);
            unmanaged_id = window.unmanaged.connect (on_window_closing);
            position_changed_id = window.position_changed.connect (on_geometry_changed);
            size_changed_id = window.size_changed.connect (on_geometry_changed);
            minimized_id = window.notify["minimized"].connect (on_minimized_changed);
            fullscreen_id = window.notify["fullscreen"].connect (on_geometry_changed);
            max_h_id = window.notify["maximized-horizontally"].connect (on_geometry_changed);
            max_v_id = window.notify["maximized-vertically"].connect (on_geometry_changed);

            var target_monitor = window.get_monitor ();
            var glide_geometry = was_visible && previous_monitor >= 0 && previous_monitor == target_monitor;
            update_geometry (glide_geometry);
        }

        public void clear () {
            disarm_watchdog ();
            disconnect_session_monitors ();
            disconnect_window_signals ();

            previewed_window = null;
            last_monitor = -1;

            if (ghost_actor != null) {
                ghost_actor.remove_all_transitions ();
                ghost_actor.opacity = 0;
                ghost_actor.visible = false;
            }
            visible = false;
            detach ();
        }

        public void detach () {
            unowned Clutter.Actor? parent = get_parent ();
            if (parent != null) {
                parent.remove_child (this);
            }
        }

        private void ensure_layer (Meta.Window? launcher_win) {
            if (wm == null) {
                return;
            }

            // Prefer stacking directly below the launcher window actor so the
            // wireframe draws above all desktop windows yet never covers the
            // launcher card itself.
            if (launcher_win != null) {
                unowned Clutter.Actor? launcher_actor = launcher_win.get_compositor_private () as Clutter.Actor;
                if (launcher_actor != null) {
                    unowned Clutter.Actor? launcher_parent = launcher_actor.get_parent ();
                    if (launcher_parent != null) {
                        if (get_parent () != launcher_parent) {
                            detach ();
                            launcher_parent.insert_child_below (this, launcher_actor);
                        } else {
                            launcher_parent.set_child_below_sibling (this, launcher_actor);
                        }
                        return;
                    }
                }
            }

            // Fallback: place in wm.ui_group directly above wm.window_group.
            unowned Clutter.Actor? ui_group = wm.ui_group;
            if (ui_group == null) {
                return;
            }

            unowned Clutter.Actor? window_group = wm.window_group;
            if (get_parent () != ui_group) {
                detach ();
                if (window_group != null && window_group.get_parent () == ui_group) {
                    ui_group.insert_child_above (this, window_group);
                } else {
                    ui_group.add_child (this);
                }
            } else if (window_group != null && window_group.get_parent () == ui_group) {
                ui_group.set_child_above_sibling (this, window_group);
            }
        }

        private void attach_session_monitors (
            Meta.Display display,
            Meta.WorkspaceManager ws_mgr,
            Meta.Window? launcher_win
        ) {
            if (tracked_launcher != launcher_win) {
                disconnect_launcher_signals ();
                tracked_launcher = launcher_win;
                launcher_had_focus = (launcher_win != null && display.get_focus_window () == launcher_win);
                if (tracked_launcher != null) {
                    launcher_unmanaging_id = tracked_launcher.unmanaging.connect (on_launcher_closed);
                    launcher_unmanaged_id = tracked_launcher.unmanaged.connect (on_launcher_closed);
                }
            } else if (tracked_launcher != null && display.get_focus_window () == tracked_launcher) {
                launcher_had_focus = true;
            }

            if (focus_window_id == 0) {
                focus_window_id = display.notify["focus-window"].connect (on_focus_window_changed);
            }

            if (active_ws_changed_id == 0) {
                active_ws_changed_id = ws_mgr.active_workspace_changed.connect (on_active_workspace_changed);
            }

            arm_watchdog (launcher_win != null);
        }

        private void arm_watchdog (bool has_launcher) {
            disarm_watchdog ();

            if (has_launcher) {
                watchdog_id = Timeout.add (LAUNCHER_WATCHDOG_MS, () => {
                    if (wm == null || tracked_launcher == null) {
                        watchdog_id = 0;
                        clear ();
                        return Source.REMOVE;
                    }

                    if (tracked_launcher.minimized || tracked_launcher.is_hidden ()) {
                        watchdog_id = 0;
                        clear ();
                        return Source.REMOVE;
                    }

                    // Confirm tracked launcher is still managed by Mutter
                    bool alive = false;
                    foreach (unowned Meta.Window w in wm.get_display ().list_all_windows ()) {
                        if (w == tracked_launcher) {
                            alive = true;
                            break;
                        }
                    }

                    if (!alive) {
                        watchdog_id = 0;
                        clear ();
                        return Source.REMOVE;
                    }

                    return Source.CONTINUE;
                });
            } else {
                // Standalone D-Bus call without an open launcher: auto-clear after safety window
                watchdog_id = Timeout.add (STANDALONE_WATCHDOG_MS, () => {
                    watchdog_id = 0;
                    clear ();
                    return Source.REMOVE;
                });
            }
        }

        private void disarm_watchdog () {
            if (watchdog_id != 0) {
                Source.remove (watchdog_id);
                watchdog_id = 0;
            }
        }

        private void on_window_closing () {
            clear ();
        }

        private void on_launcher_closed () {
            clear ();
        }

        private void on_minimized_changed () {
            if (previewed_window == null || previewed_window.minimized || previewed_window.is_hidden ()) {
                clear ();
                return;
            }
            update_geometry (false);
        }

        private void on_geometry_changed () {
            update_geometry (false);
        }

        private void on_focus_window_changed () {
            if (wm == null || tracked_launcher == null) {
                return;
            }

            unowned Meta.Window? focus = wm.get_display ().get_focus_window ();
            if (focus == tracked_launcher) {
                launcher_had_focus = true;
            } else if (launcher_had_focus) {
                clear ();
            }
        }

        private void on_active_workspace_changed () {
            if (wm == null || previewed_window == null) {
                return;
            }

            unowned Meta.Workspace? active_ws = wm.get_display ().get_workspace_manager ().get_active_workspace ();
            if (active_ws != null && !previewed_window.located_on_workspace (active_ws)) {
                clear ();
            }
        }

        private void disconnect_launcher_signals () {
            if (tracked_launcher != null) {
                if (launcher_unmanaging_id != 0) {
                    if (SignalHandler.is_connected (tracked_launcher, launcher_unmanaging_id)) {
                        SignalHandler.disconnect (tracked_launcher, launcher_unmanaging_id);
                    }
                    launcher_unmanaging_id = 0;
                }
                if (launcher_unmanaged_id != 0) {
                    if (SignalHandler.is_connected (tracked_launcher, launcher_unmanaged_id)) {
                        SignalHandler.disconnect (tracked_launcher, launcher_unmanaged_id);
                    }
                    launcher_unmanaged_id = 0;
                }
                tracked_launcher = null;
            }
            launcher_had_focus = false;
        }

        private void disconnect_session_monitors () {
            disconnect_launcher_signals ();

            if (wm != null) {
                unowned Meta.Display display = wm.get_display ();
                if (focus_window_id != 0) {
                    if (SignalHandler.is_connected (display, focus_window_id)) {
                        SignalHandler.disconnect (display, focus_window_id);
                    }
                    focus_window_id = 0;
                }

                unowned Meta.WorkspaceManager ws_mgr = display.get_workspace_manager ();
                if (active_ws_changed_id != 0) {
                    if (SignalHandler.is_connected (ws_mgr, active_ws_changed_id)) {
                        SignalHandler.disconnect (ws_mgr, active_ws_changed_id);
                    }
                    active_ws_changed_id = 0;
                }
            } else {
                focus_window_id = 0;
                active_ws_changed_id = 0;
            }
        }

        private void disconnect_window_signals () {
            if (previewed_window == null) {
                return;
            }

            if (unmanaging_id != 0) {
                if (SignalHandler.is_connected (previewed_window, unmanaging_id)) {
                    SignalHandler.disconnect (previewed_window, unmanaging_id);
                }
                unmanaging_id = 0;
            }
            if (unmanaged_id != 0) {
                if (SignalHandler.is_connected (previewed_window, unmanaged_id)) {
                    SignalHandler.disconnect (previewed_window, unmanaged_id);
                }
                unmanaged_id = 0;
            }
            if (position_changed_id != 0) {
                if (SignalHandler.is_connected (previewed_window, position_changed_id)) {
                    SignalHandler.disconnect (previewed_window, position_changed_id);
                }
                position_changed_id = 0;
            }
            if (size_changed_id != 0) {
                if (SignalHandler.is_connected (previewed_window, size_changed_id)) {
                    SignalHandler.disconnect (previewed_window, size_changed_id);
                }
                size_changed_id = 0;
            }
            if (minimized_id != 0) {
                if (SignalHandler.is_connected (previewed_window, minimized_id)) {
                    SignalHandler.disconnect (previewed_window, minimized_id);
                }
                minimized_id = 0;
            }
            if (fullscreen_id != 0) {
                if (SignalHandler.is_connected (previewed_window, fullscreen_id)) {
                    SignalHandler.disconnect (previewed_window, fullscreen_id);
                }
                fullscreen_id = 0;
            }
            if (max_h_id != 0) {
                if (SignalHandler.is_connected (previewed_window, max_h_id)) {
                    SignalHandler.disconnect (previewed_window, max_h_id);
                }
                max_h_id = 0;
            }
            if (max_v_id != 0) {
                if (SignalHandler.is_connected (previewed_window, max_v_id)) {
                    SignalHandler.disconnect (previewed_window, max_v_id);
                }
                max_v_id = 0;
            }
        }

        private void update_geometry (bool glide_geometry) {
            if (previewed_window == null) {
                return;
            }

            var frame_rect = previewed_window.get_frame_rect ();
            if (frame_rect.width <= 0 || frame_rect.height <= 0) {
                clear ();
                return;
            }

            var monitor_index = previewed_window.get_monitor ();
            last_monitor = monitor_index;
            var scale = monitor_index >= 0
                ? Gala.Utils.get_ui_scaling_factor (previewed_window.display, monitor_index)
                : 1.0f;

            ghost_actor.monitor_scale = scale;
            ghost_actor.square_corners = previewed_window.fullscreen ||
                previewed_window.maximized_horizontally ||
                previewed_window.maximized_vertically;
            ghost_actor.minimized_style = previewed_window.minimized;
            ghost_actor.content.invalidate ();

            var duration = Gala.Utils.get_animation_duration (TRANSITION_DURATION_MS);

            if (glide_geometry && duration > 0) {
                ghost_actor.visible = true;
                visible = true;

                ghost_actor.save_easing_state ();
                ghost_actor.set_easing_mode (Clutter.AnimationMode.EASE_OUT_QUAD);
                ghost_actor.set_easing_duration (duration);
                ghost_actor.set_position (frame_rect.x, frame_rect.y);
                ghost_actor.set_size (frame_rect.width, frame_rect.height);
                ghost_actor.opacity = 255;
                ghost_actor.restore_easing_state ();
            } else {
                var should_fade = (!visible || !ghost_actor.visible || ghost_actor.opacity < 255) && duration > 0;

                ghost_actor.remove_all_transitions ();
                ghost_actor.set_position (frame_rect.x, frame_rect.y);
                ghost_actor.set_size (frame_rect.width, frame_rect.height);
                ghost_actor.visible = true;
                visible = true;

                if (should_fade) {
                    ghost_actor.opacity = 0;
                    ghost_actor.save_easing_state ();
                    ghost_actor.set_easing_mode (Clutter.AnimationMode.EASE_OUT_QUAD);
                    ghost_actor.set_easing_duration (duration);
                    ghost_actor.opacity = 255;
                    ghost_actor.restore_easing_state ();
                } else {
                    ghost_actor.opacity = 255;
                }
            }
        }

        private static unowned Meta.Window? find_launcher_window (Meta.Display display) {
            foreach (unowned Meta.Window w in display.list_all_windows ()) {
                if (w.minimized || w.is_hidden ()) {
                    continue;
                }

                if (is_launcher_id (w.get_gtk_application_id ()) ||
                    is_launcher_id (w.get_wm_class ()) ||
                    is_launcher_id (w.get_wm_class_instance ())) {
                    return w;
                }
            }
            return null;
        }

        private static bool is_launcher_id (string? raw) {
            if (raw == null || raw.length == 0) {
                return false;
            }
            return raw.ascii_casecmp ("io.elementary.pantheon.launcher") == 0
                || raw.ascii_casecmp ("pantheon-launcher") == 0;
        }
    }
}
