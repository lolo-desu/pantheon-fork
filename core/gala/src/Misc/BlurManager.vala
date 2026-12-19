/*
* SPDX-License-Identifier: GPL-3.0-or-later
* SPDX-FileCopyrightText: 2025 elementary, Inc. (https://elementary.io)
 */

public class Gala.BlurManager : Object {
    private class BlurData : Object {
        public Clutter.Actor actor;
        public BackgroundBlurEffect blur_effect;
        public unowned Meta.Window window;
        public unowned Meta.WindowActor? window_actor;
        public uint left;
        public uint right;
        public uint top;
        public uint bottom;
        public uint clip_radius;
        public float blur_radius = BLUR_RADIUS;
        public ulong size_changed_id = 0;
        public ulong unmanaging_id = 0;
        public ulong actor_destroy_id = 0;
        public ulong actor_opacity_id = 0;
        public ulong blur_destroy_id = 0;
        public ulong blur_opacity_id = 0;
        public double custom_opacity = 1.0;
        public bool actor_destroyed = false;
        public bool has_valid_size = false;
        public bool is_dock_popover = false;
        public bool is_wingpanel = false;
        public int wingpanel_bar_height = 30;
        public bool closing = false;
    }

    private class PendingSizeWatch : Object {
        public unowned Meta.Window window;
        public ulong size_changed_id = 0;
        public ulong unmanaging_id = 0;
    }

    private const int BLUR_RADIUS = 12;
    private const float WINGPANEL_BLUR_RADIUS = 32.0f;
    private const uint DOCK_POPOVER_ARM_TIMEOUT_MS = 2500;
    private const uint DOCK_POPOVER_REOPEN_FALLBACK_MS = 30;
    private const uint DOCK_POPOVER_OPEN_ANIM_MS = 260;
    private const uint DOCK_POPOVER_BLUR_FADE_DELAY_MS = 75;
    private const uint DOCK_POPOVER_BLUR_FADE_MS = 175;
    private const uint DOCK_POPOVER_CLOSE_ANIM_MS = 100;
    private const uint DOCK_POPOVER_OPACITY_ANIM_MS = 140;
    private const float DOCK_POPOVER_MORPH_LIFT_PX = 64.0f;
    private const double DOCK_POPOVER_MORPH_MIN_SCALE = 0.30;
    private const int DOCK_POPOVER_MIN_WIDTH = 120;
    private const int DOCK_POPOVER_MIN_HEIGHT = 80;

    private static BlurManager instance;

    public static void init (WindowManager wm) {
        if (instance != null) {
            return;
        }

        instance = new BlurManager (wm);
    }

    public static unowned BlurManager? get_instance () {
        return instance;
    }

    public WindowManager wm { get; construct; }

    private GLib.HashTable<Meta.Window, BlurData> blurred_windows =
        new GLib.HashTable<Meta.Window, BlurData> (direct_hash, direct_equal);
    private GLib.HashTable<Meta.Window, PendingSizeWatch> pending_popover_watches =
        new GLib.HashTable<Meta.Window, PendingSizeWatch> (direct_hash, direct_equal);

    private bool dock_popover_blur_armed = false;
    private uint dock_popover_left = 21;
    private uint dock_popover_right = 21;
    private uint dock_popover_top = 21;
    private uint dock_popover_bottom = 79;
    private uint dock_popover_clip_radius = 11;
    private uint dock_popover_arm_timeout_id = 0;
    private uint dock_popover_reopen_timeout_id = 0;
    private uint wingpanel_init_idle_id = 0;
    private ulong window_entered_monitor_id = 0;
    private unowned Meta.Window? active_dock_popover = null;
    private ulong stage_dismiss_event_id = 0;
    private bool wingpanel_blur_enabled = false;

    private BlurManager (WindowManager wm) {
        Object (wm: wm);
    }

    construct {
        wingpanel_blur_enabled = read_wingpanel_blur_from_conf ();

        unowned var display = wm.get_display ();
        display.window_created.connect ((window) => {
            window.notify["mutter-hints"].connect ((obj, pspec) => parse_mutter_hints ((Meta.Window) obj));
            parse_mutter_hints (window);

            window.shown.connect ((w) => {
                if (wingpanel_blur_enabled && is_wingpanel_window (w) && !blurred_windows.contains (w)) {
                    add_blur (w, 0, 0, 0, 0, 0, WINGPANEL_BLUR_RADIUS);
                }
            });

            InternalUtils.wait_for_window_actor (window, (window_actor) => {
                if (window_actor.is_destroyed ()) {
                    return;
                }

                try_attach_armed_dock_popover (window);
                if (wingpanel_blur_enabled && is_wingpanel_window (window)) {
                    add_blur (window, 0, 0, 0, 0, 0, WINGPANEL_BLUR_RADIUS);
                }
            });
        });

        window_entered_monitor_id = display.window_entered_monitor.connect ((monitor, window) => {
            var blur_data = blurred_windows[window];
            if (blur_data == null || blur_data.actor_destroyed) {
                return;
            }

            blur_data.blur_effect.monitor_scale = get_window_ui_scale (window);
            update_blur_geometry (blur_data);
        });

        wingpanel_init_idle_id = Idle.add (() => {
            wingpanel_init_idle_id = 0;
            if (wingpanel_blur_enabled) {
                set_wingpanel_blur (true);
            }
            return Source.REMOVE;
        });
    }

    ~BlurManager () {
        if (wingpanel_init_idle_id != 0) {
            Source.remove (wingpanel_init_idle_id);
            wingpanel_init_idle_id = 0;
        }

        if (window_entered_monitor_id != 0) {
            unowned var display = wm.get_display ();
            if (display != null && SignalHandler.is_connected (display, window_entered_monitor_id)) {
                SignalHandler.disconnect (display, window_entered_monitor_id);
            }
            window_entered_monitor_id = 0;
        }

        disconnect_popover_outside_click ();
        cancel_dock_popover_timers ();
        clear_pending_popover_watches ();

        var windows = blurred_windows.get_keys ();
        foreach (unowned var window in windows) {
            remove_blur (window);
        }
    }

    private void cancel_dock_popover_timers () {
        if (dock_popover_arm_timeout_id != 0) {
            Source.remove (dock_popover_arm_timeout_id);
            dock_popover_arm_timeout_id = 0;
        }

        if (dock_popover_reopen_timeout_id != 0) {
            Source.remove (dock_popover_reopen_timeout_id);
            dock_popover_reopen_timeout_id = 0;
        }
    }

    private void remove_pending_popover_watch (Meta.Window window) {
        var watch = pending_popover_watches[window];
        if (watch == null) {
            return;
        }

        pending_popover_watches.remove (window);

        if (watch.size_changed_id != 0 && SignalHandler.is_connected (window, watch.size_changed_id)) {
            SignalHandler.disconnect (window, watch.size_changed_id);
        }
        watch.size_changed_id = 0;

        if (watch.unmanaging_id != 0 && SignalHandler.is_connected (window, watch.unmanaging_id)) {
            SignalHandler.disconnect (window, watch.unmanaging_id);
        }
        watch.unmanaging_id = 0;
    }

    private void clear_pending_popover_watches () {
        var windows = pending_popover_watches.get_keys ();
        foreach (unowned var window in windows) {
            remove_pending_popover_watch (window);
        }
    }

    private static bool is_dock_window (Meta.Window window) {
        unowned var gtk_id = window.get_gtk_application_id ();
        if (gtk_id != null && gtk_id.ascii_casecmp ("io.elementary.dock") == 0) {
            return true;
        }

        unowned var wm_class = window.get_wm_class ();
        if (wm_class != null && wm_class.ascii_casecmp ("io.elementary.dock") == 0) {
            return true;
        }

        unowned var sandbox_id = window.get_sandboxed_app_id ();
        if (sandbox_id != null && sandbox_id.ascii_casecmp ("io.elementary.dock") == 0) {
            return true;
        }

        return false;
    }

    private static bool is_dock_popover_window (Meta.Window window) {
        if (window.window_type == Meta.WindowType.TOOLTIP || window.window_type == Meta.WindowType.DND ||
            window.window_type == Meta.WindowType.DOCK) {
            return false;
        }

        unowned var parent = window.get_transient_for ();
        bool from_parent = (parent != null && parent != window && is_dock_window (parent));
        // X11 GdkX11Popup omits WM_TRANSIENT_FOR; match WM_CLASS on the popup itself.
        bool from_self = is_dock_window (window);
        if (!from_parent && !from_self) {
            return false;
        }

        switch (window.window_type) {
            case Meta.WindowType.OVERRIDE_OTHER:
            case Meta.WindowType.POPUP_MENU:
            case Meta.WindowType.DROPDOWN_MENU:
            case Meta.WindowType.MENU:
                return true;
            default:
                return window.is_override_redirect ();
        }
    }

    private static float get_window_ui_scale (Meta.Window window) {
        unowned var display = window.display;
        if (display == null) {
            return 1.0f;
        }

        var monitor_index = window.get_monitor ();
        if (monitor_index < 0) {
            monitor_index = display.get_primary_monitor ();
        }
        if (monitor_index < 0) {
            return 1.0f;
        }

        return Utils.get_ui_scaling_factor (display, monitor_index);
    }

    private static bool rect_meets_popover_min_size (Meta.Window window, Mtk.Rectangle rect) {
        var ui_scale = get_window_ui_scale (window);
        return rect.width >= Utils.scale_to_int (DOCK_POPOVER_MIN_WIDTH, ui_scale) &&
            rect.height >= Utils.scale_to_int (DOCK_POPOVER_MIN_HEIGHT, ui_scale);
    }

    private static uint compute_target_opacity (BlurData blur_data) {
        uint parent_opacity = 255U;
        if (blur_data.window_actor != null && !blur_data.window_actor.is_destroyed ()) {
            parent_opacity = blur_data.window_actor.opacity;
        }

        double scaled = (double) parent_opacity * blur_data.custom_opacity.clamp (0.0, 1.0);
        return ((uint) Math.round (scaled)).clamp (0U, 255U);
    }

    private static void update_blur_visibility (BlurData blur_data) {
        if (blur_data.actor_destroyed) {
            return;
        }

        bool animating_opacity = blur_data.actor.get_transition ("opacity") != null;
        blur_data.actor.visible = blur_data.has_valid_size && (blur_data.actor.opacity > 0U || animating_opacity);
    }

    private static void sync_blur_opacity (BlurData blur_data) {
        if (blur_data.closing || blur_data.actor_destroyed) {
            return;
        }

        blur_data.actor.opacity = compute_target_opacity (blur_data);
        update_blur_visibility (blur_data);
    }

    /**
     * Blurs the given region of the given window.
     */
    public void add_blur (Meta.Window window, uint left, uint right, uint top, uint bottom, uint clip_radius, float blur_radius_override = -1.0f) {
        unowned var window_actor = window.get_compositor_private () as Meta.WindowActor;
        if (window_actor == null || window_actor.is_destroyed ()) {
            critical ("Cannot blur actor: Actor is null");
            return;
        }

        var ui_scale = get_window_ui_scale (window);
        float target_blur_radius = blur_radius_override > 0.0f ? blur_radius_override : (float) BLUR_RADIUS;
        var blur_data = blurred_windows[window];
        if (blur_data == null) {
            var blur_effect = new BackgroundBlurEffect (target_blur_radius, (float) clip_radius, ui_scale);

            var blurred_actor = new Clutter.Actor ();
            blurred_actor.add_effect (blur_effect);
            window_actor.insert_child_below (blurred_actor, null);

            blur_data = new BlurData ();
            blur_data.actor = blurred_actor;
            blur_data.blur_effect = blur_effect;
            blur_data.window = window;
            blur_data.window_actor = window_actor;
            blur_data.left = left;
            blur_data.right = right;
            blur_data.top = top;
            blur_data.bottom = bottom;
            blur_data.clip_radius = clip_radius;
            blur_data.blur_radius = target_blur_radius;
            blur_data.is_wingpanel = is_wingpanel_window (window);
            blurred_windows[window] = blur_data;

            blur_data.size_changed_id = window.size_changed.connect (on_size_changed);
            blur_data.unmanaging_id = window.unmanaging.connect (on_window_unmanaging);
            blur_data.actor_destroy_id = window_actor.destroy.connect (() => {
                remove_blur (window);
            });
            blur_data.actor_opacity_id = window_actor.notify["opacity"].connect (() => {
                sync_blur_opacity (blur_data);
            });
            blur_data.blur_destroy_id = blurred_actor.destroy.connect (() => {
                blur_data.actor_destroyed = true;
            });
            blur_data.blur_opacity_id = blurred_actor.notify["opacity"].connect (() => {
                update_blur_visibility (blur_data);
            });

            blurred_actor.opacity = compute_target_opacity (blur_data);
        } else {
            blur_data.left = left;
            blur_data.right = right;
            blur_data.top = top;
            blur_data.bottom = bottom;

            if (blur_data.clip_radius != clip_radius || Math.fabsf (blur_data.blur_radius - target_blur_radius) > 0.1f) {
                blur_data.actor.remove_effect (blur_data.blur_effect);
                blur_data.blur_effect = new BackgroundBlurEffect (target_blur_radius, (float) clip_radius, ui_scale);
                blur_data.actor.add_effect (blur_data.blur_effect);
                blur_data.clip_radius = clip_radius;
                blur_data.blur_radius = target_blur_radius;
            } else if (Math.fabsf (blur_data.blur_effect.monitor_scale - ui_scale) > 1e-4f) {
                blur_data.blur_effect.monitor_scale = ui_scale;
            }
        }

        update_blur_geometry (blur_data);
    }

    private void update_blur_geometry (BlurData blur_data) {
        if (blur_data.actor_destroyed) {
            return;
        }

        unowned var window = blur_data.window;
        var buffer_rect = window.get_buffer_rect ();
        var frame_rect = window.get_frame_rect ();
        var x_shadow_size = frame_rect.x - buffer_rect.x;
        var y_shadow_size = frame_rect.y - buffer_rect.y;

        var monitor_scale = get_window_ui_scale (window);
        var inverse_monitor_scale = 1.0f / monitor_scale;
        if (Math.fabsf (blur_data.blur_effect.monitor_scale - monitor_scale) > 1e-4f) {
            blur_data.blur_effect.monitor_scale = monitor_scale;
        }

        int pos_x = Utils.scale_to_int (x_shadow_size, inverse_monitor_scale) + (int) blur_data.left;
        int pos_y = Utils.scale_to_int (y_shadow_size, inverse_monitor_scale) + (int) blur_data.top;
        int blur_w = Utils.scale_to_int (frame_rect.width, inverse_monitor_scale) - (int) blur_data.left - (int) blur_data.right;
        int blur_h = Utils.scale_to_int (frame_rect.height, inverse_monitor_scale) - (int) blur_data.top - (int) blur_data.bottom;

        if (blur_data.is_wingpanel) {
            // GTK3 Wingpanel (X11) expands its own window to full screen while a popover
            // is open; clamp the blur region to the top bar height so the screen never blurs.
            if (blur_h >= 16 && blur_h <= 64) {
                blur_data.wingpanel_bar_height = blur_h;
            } else if (blur_h > 64) {
                blur_h = blur_data.wingpanel_bar_height;
            }
        }

        if (blur_w > 0 && blur_h > 0) {
            blur_data.has_valid_size = true;
            blur_data.actor.set_position (pos_x, pos_y);
            blur_data.actor.set_size (blur_w, blur_h);
        } else {
            blur_data.has_valid_size = false;
        }

        update_blur_visibility (blur_data);
    }

    public void remove_blur (Meta.Window window) {
        remove_pending_popover_watch (window);

        var blur_data = blurred_windows[window];
        if (blur_data == null) {
            return;
        }

        blurred_windows.remove (window);

        if (active_dock_popover == window) {
            active_dock_popover = null;
            disconnect_popover_outside_click ();
        }

        if (blur_data.size_changed_id != 0 && SignalHandler.is_connected (window, blur_data.size_changed_id)) {
            SignalHandler.disconnect (window, blur_data.size_changed_id);
        }
        blur_data.size_changed_id = 0;

        if (blur_data.unmanaging_id != 0 && SignalHandler.is_connected (window, blur_data.unmanaging_id)) {
            SignalHandler.disconnect (window, blur_data.unmanaging_id);
        }
        blur_data.unmanaging_id = 0;

        if (blur_data.window_actor != null && !blur_data.window_actor.is_destroyed ()) {
            if (blur_data.actor_destroy_id != 0 && SignalHandler.is_connected (blur_data.window_actor, blur_data.actor_destroy_id)) {
                SignalHandler.disconnect (blur_data.window_actor, blur_data.actor_destroy_id);
            }
            if (blur_data.actor_opacity_id != 0 && SignalHandler.is_connected (blur_data.window_actor, blur_data.actor_opacity_id)) {
                SignalHandler.disconnect (blur_data.window_actor, blur_data.actor_opacity_id);
            }
        }
        blur_data.actor_destroy_id = 0;
        blur_data.actor_opacity_id = 0;
        blur_data.window_actor = null;

        if (!blur_data.actor_destroyed) {
            if (blur_data.blur_destroy_id != 0 && SignalHandler.is_connected (blur_data.actor, blur_data.blur_destroy_id)) {
                SignalHandler.disconnect (blur_data.actor, blur_data.blur_destroy_id);
            }
            blur_data.blur_destroy_id = 0;

            if (blur_data.blur_opacity_id != 0 && SignalHandler.is_connected (blur_data.actor, blur_data.blur_opacity_id)) {
                SignalHandler.disconnect (blur_data.actor, blur_data.blur_opacity_id);
            }
            blur_data.blur_opacity_id = 0;

            blur_data.actor.remove_all_transitions ();
            blur_data.actor.remove_effect (blur_data.blur_effect);

            unowned var parent = blur_data.actor.get_parent ();
            if (parent != null) {
                parent.remove_child (blur_data.actor);
            }

            blur_data.actor_destroyed = true;
            blur_data.actor.destroy ();
        }
    }

    private void attach_dock_popover_blur (Meta.Window window, bool animate_open) {
        remove_pending_popover_watch (window);

        if (active_dock_popover != null && active_dock_popover != window) {
            fade_out_dock_popover_blur (active_dock_popover);
        }

        dock_popover_blur_armed = false;
        cancel_dock_popover_timers ();
        active_dock_popover = window;

        bool was_already_blurred = blurred_windows.contains (window);
        bool was_closing = was_already_blurred && blurred_windows[window].closing;

        add_blur (
            window,
            dock_popover_left,
            dock_popover_right,
            dock_popover_top,
            dock_popover_bottom,
            dock_popover_clip_radius
        );

        var blur_data = blurred_windows[window];
        if (blur_data == null || blur_data.actor_destroyed) {
            return;
        }

        blur_data.is_dock_popover = true;
        blur_data.closing = false;
        blur_data.actor.set_pivot_point (0.5f, 1.0f);

        if (was_already_blurred && !was_closing && !animate_open) {
            // In-place inset/radius update while open or mid-open morph: preserve
            // any active open transition and custom opacity instead of snapping.
            update_blur_visibility (blur_data);
            return;
        }

        blur_data.custom_opacity = 1.0;

        uint target_opacity = compute_target_opacity (blur_data);
        var duration = animate_open ? Utils.get_animation_duration (DOCK_POPOVER_OPEN_ANIM_MS) : 0U;
        float lift_px = DOCK_POPOVER_MORPH_LIFT_PX * get_window_ui_scale (window);

        blur_data.actor.remove_all_transitions ();

        connect_popover_outside_click ();

        if (duration > 0U && (!was_already_blurred || was_closing)) {
            if (!was_already_blurred) {
                blur_data.actor.set_scale (DOCK_POPOVER_MORPH_MIN_SCALE, DOCK_POPOVER_MORPH_MIN_SCALE);
                blur_data.actor.translation_y = lift_px;
                blur_data.actor.opacity = 0U;
            }

            if (blur_data.has_valid_size && target_opacity > 0U) {
                blur_data.actor.visible = true;
            }

            // Animate geometry in exact sync with WorkspaceMorphBin (EASE_OUT_QUART, 64px lift),
            // while delaying opacity slightly so the blur NEVER appears ahead of the expanding card.
            blur_data.actor.save_easing_state ();
            blur_data.actor.set_easing_duration (duration);
            blur_data.actor.set_easing_mode (Clutter.AnimationMode.EASE_OUT_QUART);
            blur_data.actor.set_scale (1.0, 1.0);
            blur_data.actor.translation_y = 0.0f;
            blur_data.actor.restore_easing_state ();

            var fade_delay = Utils.get_animation_duration (DOCK_POPOVER_BLUR_FADE_DELAY_MS);
            var fade_dur = Utils.get_animation_duration (DOCK_POPOVER_BLUR_FADE_MS);
            blur_data.actor.save_easing_state ();
            blur_data.actor.set_easing_delay (fade_delay);
            blur_data.actor.set_easing_duration (fade_dur > 0U ? fade_dur : duration);
            blur_data.actor.set_easing_mode (Clutter.AnimationMode.EASE_OUT_CUBIC);
            blur_data.actor.opacity = target_opacity;
            blur_data.actor.restore_easing_state ();
        } else {
            blur_data.actor.set_scale (1.0, 1.0);
            blur_data.actor.translation_y = 0.0f;
            blur_data.actor.opacity = target_opacity;
        }

        update_blur_visibility (blur_data);
    }

    private void connect_popover_outside_click () {
        if (stage_dismiss_event_id != 0) {
            return;
        }
        unowned var stage = wm.stage;
        if (stage == null) {
            return;
        }
        stage_dismiss_event_id = stage.captured_event.connect (on_stage_captured_event);
    }

    private void disconnect_popover_outside_click () {
        if (stage_dismiss_event_id != 0) {
            unowned var stage = wm.stage;
            if (stage != null && SignalHandler.is_connected (stage, stage_dismiss_event_id)) {
                SignalHandler.disconnect (stage, stage_dismiss_event_id);
            }
            stage_dismiss_event_id = 0;
        }
    }

    private static bool point_in_rect (float px, float py, Mtk.Rectangle r) {
        return r.width > 0 && r.height > 0 &&
            px >= (float) r.x && px <= (float) (r.x + r.width) &&
            py >= (float) r.y && py <= (float) (r.y + r.height);
    }

    private bool on_stage_captured_event (Clutter.Event event) {
        if (active_dock_popover == null) {
            disconnect_popover_outside_click ();
            return Clutter.EVENT_PROPAGATE;
        }

        if (event.get_type () != Clutter.EventType.BUTTON_PRESS) {
            return Clutter.EVENT_PROPAGATE;
        }

        float sx, sy;
        event.get_coords (out sx, out sy);

        // Inside the popover itself -> allow normal popover interaction / drag-out
        if (point_in_rect (sx, sy, active_dock_popover.get_frame_rect ())) {
            return Clutter.EVENT_PROPAGATE;
        }

        // Inside the Dock bar itself -> allow switching workspace tiles / clicking Dock icons
        unowned var display = wm.get_display ();
        if (display != null) {
            foreach (weak Meta.Window w in display.list_all_windows ()) {
                if (is_dock_window (w) && !is_dock_popover_window (w) && point_in_rect (sx, sy, w.get_frame_rect ())) {
                    return Clutter.EVENT_PROPAGATE;
                }
            }
        }

        // Clicked anywhere outside BOTH Dock and popover -> dismiss WorkspaceGridPopover cleanly
        DesktopIntegration.request_dock_dismiss_popovers ();
        return Clutter.EVENT_PROPAGATE;
    }

    private void fade_out_dock_popover_blur (Meta.Window window) {
        var blur_data = blurred_windows[window];
        if (blur_data == null || blur_data.closing) {
            return;
        }

        blur_data.closing = true;

        var duration = Utils.get_animation_duration (DOCK_POPOVER_CLOSE_ANIM_MS);
        if (duration == 0U || blur_data.actor_destroyed || !blur_data.has_valid_size || blur_data.actor.opacity == 0U) {
            remove_blur (window);
            return;
        }

        blur_data.actor.remove_all_transitions ();
        blur_data.actor.set_pivot_point (0.5f, 1.0f);

        float lift_px = DOCK_POPOVER_MORPH_LIFT_PX * get_window_ui_scale (window);
        blur_data.actor.save_easing_state ();
        blur_data.actor.set_easing_duration (duration);
        blur_data.actor.set_easing_mode (Clutter.AnimationMode.EASE_IN_QUAD);
        blur_data.actor.set_scale (DOCK_POPOVER_MORPH_MIN_SCALE, DOCK_POPOVER_MORPH_MIN_SCALE);
        blur_data.actor.translation_y = lift_px;
        blur_data.actor.opacity = 0U;
        blur_data.actor.restore_easing_state ();

        var transition = blur_data.actor.get_transition ("opacity");
        if (transition != null) {
            transition.completed.connect (() => {
                var current = blurred_windows[window];
                if (current != null && current.closing) {
                    remove_blur (window);
                }
            });
        } else {
            remove_blur (window);
        }
    }

    private void try_attach_armed_dock_popover (Meta.Window window) {
        if (!dock_popover_blur_armed) {
            return;
        }

        if (!is_dock_popover_window (window)) {
            return;
        }

        var existing = blurred_windows[window];
        if (existing != null && existing.closing) {
            return;
        }

        var frame_rect = window.get_frame_rect ();
        if (rect_meets_popover_min_size (window, frame_rect)) {
            attach_dock_popover_blur (window, true);
            return;
        }

        if (frame_rect.width > 0 && frame_rect.height > 0) {
            // Committed with a small size (e.g. tooltip); never blur.
            return;
        }

        if (pending_popover_watches.contains (window)) {
            return;
        }

        var watch = new PendingSizeWatch ();
        watch.window = window;
        pending_popover_watches[window] = watch;

        watch.size_changed_id = window.size_changed.connect ((w) => {
            if (!dock_popover_blur_armed) {
                remove_pending_popover_watch (w);
                return;
            }

            var rect = w.get_frame_rect ();
            if (rect.width <= 0 || rect.height <= 0) {
                return;
            }

            remove_pending_popover_watch (w);
            if (rect_meets_popover_min_size (w, rect)) {
                attach_dock_popover_blur (w, true);
            }
        });

        watch.unmanaging_id = window.unmanaging.connect ((w) => {
            remove_pending_popover_watch (w);
        });
    }

    /**
     * Enables or disables compositor Gaussian blur (matching the Dock bar's exact
     * BLUR_RADIUS=12 BackgroundBlurEffect) for io.elementary.dock's workspace grid popup.
     */
    public void set_dock_popover_blur (
        bool active,
        uint left,
        uint right,
        uint top,
        uint bottom,
        uint clip_radius
    ) {
        if (!active) {
            dock_popover_blur_armed = false;
            cancel_dock_popover_timers ();
            clear_pending_popover_watches ();

            disconnect_popover_outside_click ();
            if (active_dock_popover != null) {
                unowned var target = active_dock_popover;
                active_dock_popover = null;
                fade_out_dock_popover_blur (target);
            }
            return;
        }

        dock_popover_left = left;
        dock_popover_right = right;
        dock_popover_top = top;
        dock_popover_bottom = bottom;
        dock_popover_clip_radius = clip_radius;
        dock_popover_blur_armed = true;

        cancel_dock_popover_timers ();
        dock_popover_arm_timeout_id = Timeout.add (DOCK_POPOVER_ARM_TIMEOUT_MS, () => {
            dock_popover_arm_timeout_id = 0;
            dock_popover_blur_armed = false;
            clear_pending_popover_watches ();
            return Source.REMOVE;
        });

        // If a brand-new dock popover window already mapped before this D-Bus call arrived,
        // or the active popover is updating its insets/radius, attach/update immediately.
        unowned var display = wm.get_display ();
        Meta.Window? fresh_candidate = null;
        Meta.Window? closing_candidate = null;

        foreach (weak Meta.Window window in display.list_all_windows ()) {
            if (!is_dock_popover_window (window)) {
                continue;
            }

            unowned var actor = window.get_compositor_private () as Meta.WindowActor;
            if (actor == null || actor.is_destroyed ()) {
                continue;
            }

            if (!rect_meets_popover_min_size (window, window.get_frame_rect ())) {
                continue;
            }

            var existing = blurred_windows[window];
            if (existing == null) {
                fresh_candidate = window;
            } else if (existing.closing) {
                closing_candidate = window;
            }
        }

        if (fresh_candidate != null) {
            attach_dock_popover_blur (fresh_candidate, true);
            return;
        }

        if (active_dock_popover != null) {
            var active_data = blurred_windows[active_dock_popover];
            if (active_data != null && !active_data.closing) {
                attach_dock_popover_blur (active_dock_popover, false);
                return;
            }
        }

        // If the same popover is being re-opened mid-close (no new Wayland popup will be created),
        // wait briefly for a potential new popover first, then seamlessly reverse the close fade.
        if (closing_candidate != null) {
            dock_popover_reopen_timeout_id = Timeout.add (DOCK_POPOVER_REOPEN_FALLBACK_MS, () => {
                dock_popover_reopen_timeout_id = 0;
                if (!dock_popover_blur_armed) {
                    return Source.REMOVE;
                }

                foreach (weak Meta.Window w in wm.get_display ().list_all_windows ()) {
                    var data = blurred_windows[w];
                    if (data != null && data.is_dock_popover && data.closing && rect_meets_popover_min_size (w, w.get_frame_rect ())) {
                        attach_dock_popover_blur (w, true);
                        break;
                    }
                }
                return Source.REMOVE;
            });
        }
    }

    /**
     * Smoothly modulates the active dock popover blur opacity (e.g., 0.52 during drag-out).
     */
    public void set_dock_popover_blur_opacity (double opacity) {
        if (active_dock_popover == null) {
            return;
        }

        var blur_data = blurred_windows[active_dock_popover];
        if (blur_data == null || blur_data.closing || blur_data.actor_destroyed) {
            return;
        }

        blur_data.custom_opacity = opacity.clamp (0.0, 1.0);
        uint target_opacity = compute_target_opacity (blur_data);
        var duration = Utils.get_animation_duration (DOCK_POPOVER_OPACITY_ANIM_MS);

        if (duration > 0U) {
            if (blur_data.has_valid_size && target_opacity > 0U) {
                blur_data.actor.visible = true;
            }

            blur_data.actor.save_easing_state ();
            blur_data.actor.set_easing_duration (duration);
            blur_data.actor.set_easing_mode (Clutter.AnimationMode.EASE_OUT_QUAD);
            blur_data.actor.opacity = target_opacity;
            blur_data.actor.restore_easing_state ();
        } else {
            blur_data.actor.opacity = target_opacity;
        }

        update_blur_visibility (blur_data);
    }

    private static bool read_wingpanel_blur_from_conf () {
        string path = Path.build_filename (
            Environment.get_user_config_dir (),
            "pantheon-plus",
            "settings.conf"
        );
        try {
            string contents = "";
            if (FileUtils.test (path, FileTest.IS_REGULAR) && FileUtils.get_contents (path, out contents)) {
                foreach (var raw_line in contents.split ("\n")) {
                    string line = raw_line.strip ();
                    if (line.length == 0 || line.has_prefix ("#") || line.has_prefix (";") || line.has_prefix ("[")) {
                        continue;
                    }
                    int eq = line.index_of_char ('=');
                    if (eq <= 0) {
                        continue;
                    }
                    string k = line.substring (0, eq).strip ().down ();
                    if (k == "panel_idle_bg_mode") {
                        string v = line.substring (eq + 1).strip ().down ();
                        return v != "transparent";
                    }
                }
            }
        } catch (Error e) {
            // Default to frosted auto blur on read error
        }
        return true;
    }

    private static bool is_wingpanel_window (Meta.Window window) {
        // Never match Wingpanel popovers, menus, tooltips, or transient sub-windows.
        if (window.get_transient_for () != null || window.is_override_redirect ()) {
            return false;
        }

        switch (window.window_type) {
            case Meta.WindowType.DOCK:
                break;
            case Meta.WindowType.NORMAL:
                // On Wayland, pantheon-shell PanelWindow surfaces use WindowType.NORMAL
                // and are registered with ShellClientsManager.
                unowned var shell_clients = ShellClientsManager.get_instance ();
                if (shell_clients == null || !shell_clients.is_shell_window (window)) {
                    return false;
                }
                break;
            default:
                return false;
        }

        unowned var gtk_id = window.get_gtk_application_id ();
        if (gtk_id != null &&
            (gtk_id.ascii_casecmp ("org.elementary.wingpanel") == 0 ||
             gtk_id.ascii_casecmp ("io.elementary.wingpanel") == 0)) {
            return true;
        }

        unowned var wm_class = window.get_wm_class ();
        if (wm_class != null &&
            (wm_class.ascii_casecmp ("io.elementary.wingpanel") == 0 ||
             wm_class.ascii_casecmp ("org.elementary.wingpanel") == 0)) {
            return true;
        }

        unowned var sandbox_id = window.get_sandboxed_app_id ();
        if (sandbox_id != null &&
            (sandbox_id.ascii_casecmp ("io.elementary.wingpanel") == 0 ||
             sandbox_id.ascii_casecmp ("org.elementary.wingpanel") == 0)) {
            return true;
        }

        return false;
    }

    /**
     * Enables or disables compositor Gaussian blur (BLUR_RADIUS=12 matching Dock)
     * behind Wingpanel's top bar when using a translucent over-wallpaper background.
     */
    public void set_wingpanel_blur (bool active) {
        wingpanel_blur_enabled = active;
        unowned var display = wm.get_display ();
        if (display == null) {
            return;
        }

        foreach (weak Meta.Window window in display.list_all_windows ()) {
            if (!is_wingpanel_window (window)) {
                continue;
            }

            if (active) {
                unowned var actor = window.get_compositor_private () as Meta.WindowActor;
                if (actor != null && !actor.is_destroyed ()) {
                    add_blur (window, 0, 0, 0, 0, 0, WINGPANEL_BLUR_RADIUS);
                }
            } else {
                remove_blur (window);
            }
        }
    }

    private void on_size_changed (Meta.Window window) {
        var blur_data = blurred_windows[window];
        if (blur_data == null) {
            return;
        }

        update_blur_geometry (blur_data);
    }

    private void on_window_unmanaging (Meta.Window window) {
        remove_blur (window);
    }

    //X11 only
    private void parse_mutter_hints (Meta.Window window) {
        if (window.mutter_hints == null) {
            return;
        }

        var mutter_hints = window.mutter_hints.split (":");
        foreach (var mutter_hint in mutter_hints) {
            var split = mutter_hint.split ("=");

            if (split.length != 2) {
                continue;
            }

            var key = split[0];
            var val = split[1];

            switch (key) {
                case "blur":
                    var split_val = val.split (",");
                    if (split_val.length != 5) {
                        break;
                    }

                    uint parsed_left = 0, parsed_right = 0, parsed_top = 0, parsed_bottom = 0, parsed_clip_radius = 0;
                    if (
                        uint.try_parse (split_val[0], out parsed_left) &&
                        uint.try_parse (split_val[1], out parsed_right) &&
                        uint.try_parse (split_val[2], out parsed_top) &&
                        uint.try_parse (split_val[3], out parsed_bottom) &&
                        uint.try_parse (split_val[4], out parsed_clip_radius)
                    ) {
                        add_blur (window, parsed_left, parsed_right, parsed_top, parsed_bottom, parsed_clip_radius);
                    } else {
                        warning ("Failed to parse %s as width and height", val);
                    }

                    break;
                default:
                    break;
            }
        }
    }
}
