/*
 * Copyright 2026 elementary, Inc. <https://elementary.io>
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/**
 * Pure-line hollow window outline preview shown while cycling in WindowSwitcher.
 *
 * Layered directly below WindowSwitcher inside ui_group so it traces ONLY the
 * selected window's exact shape and screen position (multi-monitor aware) using
 * a tactile double-rim outline with 0% interior fill, leaving foreground windows
 * completely crystal-clear and untinted.
 */
public class Gala.WindowSwitcherPreview : Clutter.Actor {
    private const double DEFAULT_GHOST_CORNER_RADIUS = 10.0;
    private const string ROUNDED_CORNERS_CONF_NAME = "gala-rounded-corners.conf";
    private const double GUARD_BORDER_WIDTH = 1.1;
    private const double MAIN_BORDER_WIDTH = 2.2;
    private const double INNER_BORDER_WIDTH = 1.0;
    private const double DASH_LENGTH = 7.0;
    private const double DASH_GAP = 5.0;
    private const uint TRANSITION_DURATION_MS = 90;
    private const uint8 FALLBACK_ACCENT_R = 0x36;
    private const uint8 FALLBACK_ACCENT_G = 0x89;
    private const uint8 FALLBACK_ACCENT_B = 0xe6;

    private class GhostOutlineActor : CanvasActor {
        public float monitor_scale { get; set; default = 1.0f; }
        public double corner_radius { get; set; default = DEFAULT_GHOST_CORNER_RADIUS; }
        public bool square_corners { get; set; default = false; }
        public bool minimized_style { get; set; default = false; }

        private ulong color_scheme_id = 0;
        private ulong accent_color_id = 0;

        construct {
            reactive = false;

            unowned var style_manager = Drawing.StyleManager.get_instance ();
            color_scheme_id = style_manager.notify["prefers-color-scheme"].connect (() => content.invalidate ());
            accent_color_id = style_manager.notify["theme-accent-color"].connect (() => content.invalidate ());
        }

        public override void destroy () {
            unowned var style_manager = Drawing.StyleManager.get_instance ();
            if (color_scheme_id != 0) {
                SignalHandler.disconnect (style_manager, color_scheme_id);
                color_scheme_id = 0;
            }
            if (accent_color_id != 0) {
                SignalHandler.disconnect (style_manager, accent_color_id);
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

            unowned var style_manager = Drawing.StyleManager.get_instance ();
            var is_dark = style_manager.prefers_color_scheme == Drawing.StyleManager.ColorScheme.DARK;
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
            //   1. Outer 1px dark contrast guard (keeps outline crisp over bright white windows)
            //   2. Main 2px rounded top-lit accent bevel stroke
            //   3. Inner 1px delicate white specular bevel edge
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

            // 1. Outer 1px dark contrast guard line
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

            // 2. Main 2px crisp rounded accent bevel stroke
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

            // 3. Inner 1px delicate white specular bevel line (interior stays 100% transparent)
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
                Drawing.Utilities.cairo_rounded_rectangle (ctx, x, y, w, h, radius);
            }
        }
    }

    private Meta.Window? previewed_window = null;
    private GhostOutlineActor ghost_actor;
    private int last_monitor = -1;
    private double configured_corner_radius = DEFAULT_GHOST_CORNER_RADIUS;
    private string rounded_corners_conf_path = "";
    private FileMonitor? rounded_corners_dir_monitor = null;

    private ulong unmanaging_id = 0;
    private ulong unmanaged_id = 0;
    private ulong position_changed_id = 0;
    private ulong size_changed_id = 0;
    private ulong minimized_id = 0;
    private ulong fullscreen_id = 0;
    private ulong max_h_id = 0;
    private ulong max_v_id = 0;

    construct {
        reactive = false;
        visible = false;

        ghost_actor = new GhostOutlineActor () {
            visible = false,
            opacity = 0
        };
        add_child (ghost_actor);

        setup_rounded_corners_config ();
    }

    private void setup_rounded_corners_config () {
        var config_dir = Environment.get_user_config_dir ();
        rounded_corners_conf_path = Path.build_filename (config_dir, ROUNDED_CORNERS_CONF_NAME);
        reload_corner_radius ();

        try {
            var dir_file = File.new_for_path (config_dir);
            if (dir_file.query_exists ()) {
                rounded_corners_dir_monitor = dir_file.monitor_directory (FileMonitorFlags.WATCH_MOVES, null);
                rounded_corners_dir_monitor.changed.connect ((file, other_file, event_type) => {
                    bool matches = (file != null && file.get_basename () == ROUNDED_CORNERS_CONF_NAME) ||
                                   (other_file != null && other_file.get_basename () == ROUNDED_CORNERS_CONF_NAME);
                    if (!matches) {
                        return;
                    }
                    if (event_type == FileMonitorEvent.CHANGED ||
                        event_type == FileMonitorEvent.CHANGES_DONE_HINT ||
                        event_type == FileMonitorEvent.CREATED ||
                        event_type == FileMonitorEvent.DELETED ||
                        event_type == FileMonitorEvent.MOVED_IN ||
                        event_type == FileMonitorEvent.RENAMED) {
                        reload_corner_radius ();
                    }
                });
            }
        } catch (Error e) {
            debug ("WindowSwitcherPreview: failed to monitor %s: %s", config_dir, e.message);
        }
    }

    private void reload_corner_radius () {
        double radius = DEFAULT_GHOST_CORNER_RADIUS;

        try {
            string contents = "";
            if (FileUtils.test (rounded_corners_conf_path, FileTest.IS_REGULAR) &&
                FileUtils.get_contents (rounded_corners_conf_path, out contents)) {
                foreach (var raw_line in contents.split ("\n")) {
                    var line = raw_line.strip ();
                    if (line == "" || line.has_prefix ("#") || line.has_prefix (";") || line.has_prefix ("[")) {
                        continue;
                    }
                    int eq = line.index_of_char ('=');
                    if (eq <= 0) {
                        continue;
                    }
                    var key = line.substring (0, eq).strip ();
                    var val = line.substring (eq + 1).strip ();
                    if (key == "radius") {
                        double parsed = 0.0;
                        if (double.try_parse (val, out parsed)) {
                            radius = parsed.clamp (0.0, 48.0);
                        }
                    }
                }
            }
        } catch (Error e) {
            debug ("WindowSwitcherPreview: failed to read %s: %s", rounded_corners_conf_path, e.message);
        }

        configured_corner_radius = radius;
        if (ghost_actor != null) {
            ghost_actor.corner_radius = configured_corner_radius;
            if (visible && ghost_actor.visible) {
                ghost_actor.content.invalidate ();
            }
        }
    }

    public override void destroy () {
        if (rounded_corners_dir_monitor != null) {
            rounded_corners_dir_monitor.cancel ();
            rounded_corners_dir_monitor = null;
        }
        clear ();
        base.destroy ();
    }

    public void show_window (Meta.Window? window) {
        if (window == null) {
            clear ();
            return;
        }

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
        minimized_id = window.notify["minimized"].connect (on_geometry_changed);
        fullscreen_id = window.notify["fullscreen"].connect (on_geometry_changed);
        max_h_id = window.notify["maximized-horizontally"].connect (on_geometry_changed);
        max_v_id = window.notify["maximized-vertically"].connect (on_geometry_changed);

        var target_monitor = window.get_monitor ();
        var glide_geometry = was_visible && previous_monitor >= 0 && previous_monitor == target_monitor;
        update_geometry (glide_geometry);
    }

    public void clear () {
        disconnect_window_signals ();

        previewed_window = null;
        last_monitor = -1;

        ghost_actor.remove_all_transitions ();
        ghost_actor.opacity = 0;
        ghost_actor.visible = false;
        visible = false;
    }

    private void on_window_closing () {
        clear ();
    }

    private void on_geometry_changed () {
        update_geometry (false);
    }

    private void disconnect_window_signals () {
        if (previewed_window == null) {
            return;
        }

        if (unmanaging_id != 0) {
            SignalHandler.disconnect (previewed_window, unmanaging_id);
            unmanaging_id = 0;
        }
        if (unmanaged_id != 0) {
            SignalHandler.disconnect (previewed_window, unmanaged_id);
            unmanaged_id = 0;
        }
        if (position_changed_id != 0) {
            SignalHandler.disconnect (previewed_window, position_changed_id);
            position_changed_id = 0;
        }
        if (size_changed_id != 0) {
            SignalHandler.disconnect (previewed_window, size_changed_id);
            size_changed_id = 0;
        }
        if (minimized_id != 0) {
            SignalHandler.disconnect (previewed_window, minimized_id);
            minimized_id = 0;
        }
        if (fullscreen_id != 0) {
            SignalHandler.disconnect (previewed_window, fullscreen_id);
            fullscreen_id = 0;
        }
        if (max_h_id != 0) {
            SignalHandler.disconnect (previewed_window, max_h_id);
            max_h_id = 0;
        }
        if (max_v_id != 0) {
            SignalHandler.disconnect (previewed_window, max_v_id);
            max_v_id = 0;
        }
    }

    private void update_geometry (bool glide_geometry) {
        if (previewed_window == null) {
            return;
        }

        var frame_rect = previewed_window.get_frame_rect ();
        if (frame_rect.width <= 0 || frame_rect.height <= 0) {
            ghost_actor.remove_all_transitions ();
            ghost_actor.opacity = 0;
            ghost_actor.visible = false;
            visible = false;
            last_monitor = -1;
            return;
        }

        var monitor_index = previewed_window.get_monitor ();
        last_monitor = monitor_index;
        var scale = monitor_index >= 0
            ? Utils.get_ui_scaling_factor (previewed_window.display, monitor_index)
            : 1.0f;

        ghost_actor.monitor_scale = scale;
        ghost_actor.corner_radius = configured_corner_radius;
        ghost_actor.square_corners = previewed_window.fullscreen ||
            previewed_window.maximized_horizontally ||
            previewed_window.maximized_vertically;
        ghost_actor.minimized_style = previewed_window.minimized;
        ghost_actor.content.invalidate ();

        var duration = Utils.get_animation_duration (TRANSITION_DURATION_MS);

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
}
