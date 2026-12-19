/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Per-window lifecycle manager attaching/detaching RoundedCornersEffect cleanly.
 *
 * Design notes:
 *  - Covers ALL normal, dialog, modal-dialog, and utility windows across Wayland and
 *    XWayland (GTK4, GTK3, libadwaita, Firefox, Electron/Antigravity/Discord/QQ with
 *    Wayland subsurfaces, Steam borderless depth=32 XWayland, Qt, WeChat, SSD X11).
 *  - Does NOT reject Wayland subsurface apps whose root buffer_rect is < 16px (e.g.
 *    Chromium/Electron Ozone Wayland) — relies on frame_rect instead.
 *  - Tracks window_created, window.shown, notify::allocation, notify::window-type,
 *    first-frame, effects-completed, compositor window_group/top_window_group, and
 *    display.restacked so no late-created or remapped MetaWindowActor is ever missed.
 *  - Fullscreen, maximized, half-tiled, and minimized windows have the effect REMOVED
 *    (not merely disabled) so Mutter 51 Direct Scanout / unredirect stays active at 200Hz.
 */

namespace GalaRoundedCorners {

    public class TrackedWindow : GLib.Object {
        public const string EFFECT_NAME = "gala-rounded-corners";

        private unowned Meta.Window window;
        private unowned Meta.Display display;
        private unowned Config config;
        private unowned WindowTracker manager;

        private unowned Meta.WindowActor? window_actor = null;
        private RoundedCornersEffect? effect = null;
        private bool disposed = false;
        private string last_debug_state = "";

        private ulong win_size_id = 0;
        private ulong win_pos_id = 0;
        private ulong win_shown_id = 0;
        private ulong win_max_h_id = 0;
        private ulong win_max_v_id = 0;
        private ulong win_fs_id = 0;
        private ulong win_min_id = 0;
        private ulong win_wmclass_id = 0;
        private ulong win_type_id = 0;
        private ulong win_appid_id = 0;
        private ulong win_focus_id = 0;
        private ulong win_unmanaging_id = 0;
        private ulong win_unmanaged_id = 0;

        private ulong wa_alloc_id = 0;
        private ulong wa_vis_id = 0;
        private ulong wa_scale_id = 0;
        private ulong wa_first_frame_id = 0;
        private ulong wa_effects_done_id = 0;
        private ulong wa_destroy_id = 0;

        public TrackedWindow (
            Meta.Window window,
            Meta.Display display,
            Config config,
            WindowTracker manager
        ) {
            this.window = window;
            this.display = display;
            this.config = config;
            this.manager = manager;

            win_size_id = window.size_changed.connect (sync);
            win_pos_id = window.position_changed.connect (sync);
            win_shown_id = window.shown.connect (sync);
            win_max_h_id = window.notify["maximized-horizontally"].connect (sync);
            win_max_v_id = window.notify["maximized-vertically"].connect (sync);
            win_fs_id = window.notify["fullscreen"].connect (sync);
            win_min_id = window.notify["minimized"].connect (sync);
            win_wmclass_id = window.notify["wm-class"].connect (sync);
            win_type_id = window.notify["window-type"].connect (sync);
            win_appid_id = window.notify["gtk-application-id"].connect (sync);
            win_focus_id = window.notify["appears-focused"].connect (on_focus_changed);
            win_unmanaging_id = window.unmanaging.connect (on_window_closing);
            win_unmanaged_id = window.unmanaged.connect (on_window_closing);

            bind_window_actor (window.get_compositor_private () as Meta.WindowActor);
            sync ();
        }

        public void bind_window_actor (Meta.WindowActor? actor) {
            if (disposed || actor == null || actor == window_actor || actor.is_destroyed ()) {
                return;
            }
            unbind_window_actor ();
            window_actor = actor;
            wa_alloc_id = window_actor.notify["allocation"].connect (sync);
            wa_vis_id = window_actor.notify["visible"].connect (sync);
            wa_scale_id = window_actor.notify["resource-scale"].connect (sync);
            wa_first_frame_id = window_actor.first_frame.connect (sync);
            wa_effects_done_id = window_actor.effects_completed.connect (sync);
            wa_destroy_id = window_actor.destroy.connect (() => {
                if (effect != null) {
                    effect.set_meta_window (null);
                    effect = null;
                }
                clear_window_actor_refs ();
            });
        }

        public void sync () {
            if (disposed) {
                return;
            }

            if (window_actor == null || window_actor.is_destroyed ()) {
                unowned var live_actor = window.get_compositor_private () as Meta.WindowActor;
                if (live_actor != null && !live_actor.is_destroyed ()) {
                    bind_window_actor (live_actor);
                }
            }

            if (window_actor == null || window_actor.is_destroyed ()) {
                detach_effect_only ();
                log_debug_state (false, "no-actor");
                return;
            }

            string reason;
            if (!should_round (out reason)) {
                detach_effect_only ();
                log_debug_state (false, reason);
                return;
            }

            if (effect == null || window_actor.get_effect (EFFECT_NAME) != effect) {
                window_actor.remove_effect_by_name (EFFECT_NAME);
                effect = new RoundedCornersEffect (window);
                window_actor.add_effect_with_name (EFFECT_NAME, effect);
            }

            update_style ();
            log_debug_state (true, "attached");
        }

        public void dispose_tracking () {
            if (disposed) {
                return;
            }
            disposed = true;

            unbind_window_actor ();

            disconnect_if_set (window, ref win_size_id);
            disconnect_if_set (window, ref win_pos_id);
            disconnect_if_set (window, ref win_shown_id);
            disconnect_if_set (window, ref win_max_h_id);
            disconnect_if_set (window, ref win_max_v_id);
            disconnect_if_set (window, ref win_fs_id);
            disconnect_if_set (window, ref win_min_id);
            disconnect_if_set (window, ref win_wmclass_id);
            disconnect_if_set (window, ref win_type_id);
            disconnect_if_set (window, ref win_appid_id);
            disconnect_if_set (window, ref win_focus_id);
            disconnect_if_set (window, ref win_unmanaging_id);
            disconnect_if_set (window, ref win_unmanaged_id);
        }

        private void on_focus_changed () {
            if (!disposed && effect != null) {
                effect.queue_repaint ();
            }
        }

        private void on_window_closing () {
            manager.untrack_window (window);
        }

        private bool should_round (out string reason) {
            if (!config.enabled || config.radius <= 0.5f) {
                reason = "disabled";
                return false;
            }

            if (window.is_override_redirect ()) {
                reason = "override-redirect";
                return false;
            }

            switch (window.get_window_type ()) {
                case Meta.WindowType.NORMAL:
                case Meta.WindowType.DIALOG:
                case Meta.WindowType.MODAL_DIALOG:
                case Meta.WindowType.UTILITY:
                    break;
                default:
                    reason = "type=%d".printf ((int) window.get_window_type ());
                    return false;
            }

            // On the normal desktop, completely remove the effect for fullscreen (preserves
            // 200Hz Direct Scanout), maximized, half-tiled, and minimized windows.
            // During Multitasking View / Window Overview, round them so overview cards share
            // smooth uniform corners with floating windows (and Gala's WindowClone ShadowEffect).
            bool in_overview = config.round_in_overview && manager.overview_active;
            bool is_fullscreen = window.is_fullscreen ();
#if HAS_MUTTER14
            bool is_maximized = window.get_maximized () != 0 ||
#else
            bool is_maximized = window.is_maximized () ||
#endif
                window.maximized_horizontally ||
                window.maximized_vertically;
            bool is_tiled = window.get_tile_match () != null;
            bool is_minimized = window.minimized;

            if (!in_overview) {
                if (is_fullscreen) {
                    reason = "fullscreen";
                    return false;
                }
                if (is_maximized) {
                    reason = "maximized";
                    return false;
                }
                if (is_tiled) {
                    reason = "tiled";
                    return false;
                }
                if (is_minimized) {
                    reason = "minimized";
                    return false;
                }
            }

            if (config.is_excluded (
                    window.get_wm_class (),
                    window.get_wm_class_instance (),
                    window.get_gtk_application_id ())) {
                reason = "excluded";
                return false;
            }

            // Check ONLY frame_rect (never reject on buffer_rect < 16, because Electron/Chromium
            // Ozone Wayland apps like Antigravity may use a 1x1 root wl_surface + GPU subsurfaces).
            Mtk.Rectangle frame = window.get_frame_rect ();
            if (frame.width < 16 || frame.height < 16) {
                reason = "frame-small(%dx%d)".printf (frame.width, frame.height);
                return false;
            }

            reason = (in_overview && (is_fullscreen || is_maximized || is_tiled || is_minimized))
                ? "ok-overview"
                : "ok";
            return true;
        }

        private void log_debug_state (bool attached, string reason) {
            if (!config.debug_logging) {
                last_debug_state = "";
                return;
            }
            Mtk.Rectangle frame = window.get_frame_rect ();
            Mtk.Rectangle buf = window.get_buffer_rect ();
            string wmc = window.get_wm_class () ?? "(null)";
            string appid = window.get_gtk_application_id () ?? "(null)";
            float inset_px = compute_window_inset_px ();
            string state = "%s|%s|%s|%d,%d,%dx%d|%dx%d|%.1f".printf (
                attached ? "ON" : "OFF",
                reason,
                wmc,
                frame.x, frame.y, frame.width, frame.height,
                buf.width, buf.height,
                inset_px
            );
            if (state != last_debug_state) {
                last_debug_state = state;
                message (
                    "gala-rounded-corners[debug]: %s (%s) wm_class=%s app_id=%s type=%d client=%d inset=%.1fpx frame=%d,%d %dx%d buf=%d,%d %dx%d",
                    attached ? "ATTACHED" : "SKIPPED",
                    reason,
                    wmc,
                    appid,
                    (int) window.get_window_type (),
                    (int) window.get_client_type (),
                    inset_px,
                    frame.x, frame.y, frame.width, frame.height,
                    buf.x, buf.y, buf.width, buf.height
                );
            }
        }

        private void detach_effect_only () {
            if (effect != null) {
                effect.set_meta_window (null);
                if (window_actor != null && !window_actor.is_destroyed ()) {
                    window_actor.remove_effect (effect);
                }
            }
            effect = null;
        }

        private void unbind_window_actor () {
            if (window_actor != null) {
                if (effect != null) {
                    effect.set_meta_window (null);
                    if (!window_actor.is_destroyed ()) {
                        window_actor.remove_effect (effect);
                    }
                }
                disconnect_if_set (window_actor, ref wa_alloc_id);
                disconnect_if_set (window_actor, ref wa_vis_id);
                disconnect_if_set (window_actor, ref wa_scale_id);
                disconnect_if_set (window_actor, ref wa_first_frame_id);
                disconnect_if_set (window_actor, ref wa_effects_done_id);
                disconnect_if_set (window_actor, ref wa_destroy_id);
            }
            effect = null;
            window_actor = null;
        }

        private void clear_window_actor_refs () {
            wa_alloc_id = 0;
            wa_vis_id = 0;
            wa_scale_id = 0;
            wa_first_frame_id = 0;
            wa_effects_done_id = 0;
            wa_destroy_id = 0;
            window_actor = null;
        }

        private float compute_window_inset_px () {
            // Steam borderless depth=32 XWayland windows (Main, Friends, Settings, Chat)
            // include a 1px black/transparent outer rim inside frame_rect while drawing their
            // visible chrome/bevel 1px inward. Insetting bounds by 1.0 physical px strips the
            // stray black left spike and aligns all Steam windows to the exact 10.0px circle.
            string? wmc = window.get_wm_class ();
            if (wmc != null) {
                string low = wmc.down ();
                if (low == "steam" || low == "steamwebhelper") {
                    return 1.0f;
                }
            }
            string? wmi = window.get_wm_class_instance ();
            if (wmi != null) {
                string low = wmi.down ();
                if (low == "steam" || low == "steamwebhelper") {
                    return 1.0f;
                }
            }
            return 0.0f;
        }

        private void update_style () {
            if (effect == null || window_actor == null || window_actor.is_destroyed ()) {
                return;
            }

            float scale = 1.0f;
            int mon = window.get_monitor ();
            if (mon >= 0) {
                scale = display.get_monitor_scale (mon);
            }
            if (scale <= 0.25f) {
                scale = window_actor.get_resource_scale ();
            }
            if (scale <= 0.25f) {
                scale = 1.0f;
            }

            float resolved_border = config.resolve_border_alpha (manager.dark_mode);
            float resolved_hilite = config.resolve_hilite_alpha (manager.dark_mode);
            float inset_px = compute_window_inset_px ();

            // Outer perimeter hairline is crisp dark black (matches elementary OS 8 native window.csd)
            effect.update_style (
                config.radius,
                scale,
                config.keep_csd_shadows,
                resolved_border,
                0.0f,
                0.0f,
                0.0f,
                resolved_hilite,
                inset_px,
                manager.overview_active
            );
            effect.queue_repaint ();
        }

        private static void disconnect_if_set (GLib.Object? obj, ref ulong id) {
            if (obj != null && id != 0) {
                if (SignalHandler.is_connected (obj, id)) {
                    obj.disconnect (id);
                }
            }
            id = 0;
        }
    }

    public class WindowTracker : GLib.Object {
        public bool dark_mode { get; set; default = false; }
        public bool overview_active { get; private set; default = false; }

        private unowned Gala.WindowManager wm;
        private unowned Meta.Display display;
        private Config config;
        private HashTable<unowned Meta.Window, TrackedWindow> tracked;

        private ulong window_created_id = 0;
        private ulong window_monitor_id = 0;
        private ulong restacked_id = 0;
        private ulong window_group_added_id = 0;
        private ulong window_group_vis_id = 0;
        private ulong ui_group_added_id = 0;
        private ulong ui_group_removed_id = 0;
        private ulong mtv_vis_id = 0;
        private ulong mtv_destroy_id = 0;
        private ulong overview_vis_id = 0;
        private ulong overview_destroy_id = 0;
        private ulong comp_wg_added_id = 0;
        private ulong comp_top_wg_added_id = 0;
        private ulong config_changed_id = 0;

        private unowned Clutter.Actor? multitasking_view = null;
        private unowned Clutter.Actor? window_overview = null;
        private unowned Clutter.Actor? comp_wg = null;
        private unowned Clutter.Actor? comp_top_wg = null;

        public WindowTracker (Gala.WindowManager wm, Config config) {
            this.wm = wm;
            this.display = wm.get_display ();
            this.config = config;
            this.tracked = new HashTable<unowned Meta.Window, TrackedWindow> (direct_hash, direct_equal);

            config_changed_id = config.changed.connect (sync_all);
            window_created_id = display.window_created.connect (on_window_created);
            window_monitor_id = display.window_entered_monitor.connect (on_window_entered_monitor);
            restacked_id = display.restacked.connect (scan_all_window_actors);
            window_group_added_id = wm.window_group.child_added.connect (on_window_group_child_added);
            window_group_vis_id = wm.window_group.notify["visible"].connect (update_overview_state);

            if (wm.ui_group != null) {
                ui_group_added_id = wm.ui_group.child_added.connect (on_ui_group_child_added);
                ui_group_removed_id = wm.ui_group.child_removed.connect (on_ui_group_child_removed);
                scan_ui_group_for_overview ();
            }

#if HAS_MUTTER14
            comp_wg = display.get_window_group ();
            if (comp_wg != null && comp_wg != wm.window_group) {
                comp_wg_added_id = comp_wg.child_added.connect (on_window_group_child_added);
            }
            comp_top_wg = display.get_top_window_group ();
#else
            unowned Meta.Compositor compositor = display.get_compositor ();
            comp_wg = compositor.get_window_group ();
            if (comp_wg != null && comp_wg != wm.window_group) {
                comp_wg_added_id = comp_wg.child_added.connect (on_window_group_child_added);
            }
            comp_top_wg = compositor.get_top_window_group ();
#endif
            if (comp_top_wg != null && comp_top_wg != wm.window_group && comp_top_wg != comp_wg) {
                comp_top_wg_added_id = comp_top_wg.child_added.connect (on_window_group_child_added);
            }

            overview_active = compute_overview_active ();
            scan_all_window_actors ();
        }

        public void sync_all () {
            scan_all_window_actors ();
            tracked.foreach ((w, tw) => {
                tw.sync ();
            });
        }

        public void untrack_window (Meta.Window window) {
            TrackedWindow? tw = tracked.lookup (window);
            if (tw != null) {
                tw.dispose_tracking ();
                tracked.remove (window);
            }
        }

        public void destroy () {
            if (window_created_id != 0 && SignalHandler.is_connected (display, window_created_id)) {
                display.disconnect (window_created_id);
            }
            window_created_id = 0;

            if (window_monitor_id != 0 && SignalHandler.is_connected (display, window_monitor_id)) {
                display.disconnect (window_monitor_id);
            }
            window_monitor_id = 0;

            if (restacked_id != 0 && SignalHandler.is_connected (display, restacked_id)) {
                display.disconnect (restacked_id);
            }
            restacked_id = 0;

            if (window_group_added_id != 0 && SignalHandler.is_connected (wm.window_group, window_group_added_id)) {
                wm.window_group.disconnect (window_group_added_id);
            }
            window_group_added_id = 0;

            if (window_group_vis_id != 0 && SignalHandler.is_connected (wm.window_group, window_group_vis_id)) {
                wm.window_group.disconnect (window_group_vis_id);
            }
            window_group_vis_id = 0;

            if (wm.ui_group != null) {
                if (ui_group_added_id != 0 && SignalHandler.is_connected (wm.ui_group, ui_group_added_id)) {
                    wm.ui_group.disconnect (ui_group_added_id);
                }
                if (ui_group_removed_id != 0 && SignalHandler.is_connected (wm.ui_group, ui_group_removed_id)) {
                    wm.ui_group.disconnect (ui_group_removed_id);
                }
            }
            ui_group_added_id = 0;
            ui_group_removed_id = 0;

            unbind_multitasking_view ();
            unbind_window_overview ();

            if (comp_wg != null && comp_wg_added_id != 0 && SignalHandler.is_connected (comp_wg, comp_wg_added_id)) {
                comp_wg.disconnect (comp_wg_added_id);
            }
            comp_wg_added_id = 0;
            comp_wg = null;

            if (comp_top_wg != null && comp_top_wg_added_id != 0 && SignalHandler.is_connected (comp_top_wg, comp_top_wg_added_id)) {
                comp_top_wg.disconnect (comp_top_wg_added_id);
            }
            comp_top_wg_added_id = 0;
            comp_top_wg = null;

            if (config_changed_id != 0 && SignalHandler.is_connected (config, config_changed_id)) {
                config.disconnect (config_changed_id);
            }
            config_changed_id = 0;

            tracked.foreach ((w, tw) => {
                tw.dispose_tracking ();
            });
            tracked.remove_all ();
        }

        private void scan_ui_group_for_overview () {
            if (wm.ui_group == null) {
                return;
            }
            for (unowned Clutter.Actor? child = wm.ui_group.get_first_child ();
                 child != null;
                 child = child.get_next_sibling ()) {
                maybe_bind_overview_actor (child);
            }
        }

        private void on_ui_group_child_added (Clutter.Actor child) {
            maybe_bind_overview_actor (child);
            update_overview_state ();
        }

        private void on_ui_group_child_removed (Clutter.Actor child) {
            if (child == multitasking_view) {
                unbind_multitasking_view ();
                update_overview_state ();
            } else if (child == window_overview) {
                unbind_window_overview ();
                update_overview_state ();
            }
        }

        private void maybe_bind_overview_actor (Clutter.Actor child) {
            string type_name = child.get_type ().name ();
            if (type_name == "GalaMultitaskingView" && child != multitasking_view) {
                unbind_multitasking_view ();
                multitasking_view = child;
                mtv_vis_id = multitasking_view.notify["visible"].connect (update_overview_state);
                mtv_destroy_id = multitasking_view.destroy.connect (() => {
                    mtv_vis_id = 0;
                    mtv_destroy_id = 0;
                    multitasking_view = null;
                    update_overview_state ();
                });
            } else if (type_name == "GalaWindowOverview" && child != window_overview) {
                unbind_window_overview ();
                window_overview = child;
                overview_vis_id = window_overview.notify["visible"].connect (update_overview_state);
                overview_destroy_id = window_overview.destroy.connect (() => {
                    overview_vis_id = 0;
                    overview_destroy_id = 0;
                    window_overview = null;
                    update_overview_state ();
                });
            }
        }

        private void unbind_multitasking_view () {
            if (multitasking_view != null) {
                if (mtv_vis_id != 0 && SignalHandler.is_connected (multitasking_view, mtv_vis_id)) {
                    multitasking_view.disconnect (mtv_vis_id);
                }
                if (mtv_destroy_id != 0 && SignalHandler.is_connected (multitasking_view, mtv_destroy_id)) {
                    multitasking_view.disconnect (mtv_destroy_id);
                }
            }
            mtv_vis_id = 0;
            mtv_destroy_id = 0;
            multitasking_view = null;
        }

        private void unbind_window_overview () {
            if (window_overview != null) {
                if (overview_vis_id != 0 && SignalHandler.is_connected (window_overview, overview_vis_id)) {
                    window_overview.disconnect (overview_vis_id);
                }
                if (overview_destroy_id != 0 && SignalHandler.is_connected (window_overview, overview_destroy_id)) {
                    window_overview.disconnect (overview_destroy_id);
                }
            }
            overview_vis_id = 0;
            overview_destroy_id = 0;
            window_overview = null;
        }

        private bool compute_overview_active () {
            if (multitasking_view != null && multitasking_view.visible) {
                return true;
            }
            if (window_overview != null && window_overview.visible) {
                return true;
            }
            if (!wm.window_group.visible) {
                return true;
            }
            return false;
        }

        private void update_overview_state () {
            bool active = compute_overview_active ();
            if (active == overview_active) {
                return;
            }
            overview_active = active;
            if (config.debug_logging) {
                message ("gala-rounded-corners[debug]: overview_active=%s (mtv=%s overview=%s wg=%s)",
                    overview_active ? "true" : "false",
                    (multitasking_view != null && multitasking_view.visible) ? "vis" : "hid",
                    (window_overview != null && window_overview.visible) ? "vis" : "hid",
                    wm.window_group.visible ? "vis" : "hid");
            }
            sync_all ();
            if (overview_active) {
                if (multitasking_view != null && multitasking_view.visible) {
                    multitasking_view.queue_redraw ();
                }
                if (window_overview != null && window_overview.visible) {
                    window_overview.queue_redraw ();
                }
                if (wm.ui_group != null) {
                    wm.ui_group.queue_redraw ();
                }
            }
        }

        private void scan_all_window_actors () {
#if HAS_MUTTER14
            foreach (unowned Meta.WindowActor actor in display.get_window_actors ()) {
#else
            foreach (unowned Meta.WindowActor actor in display.get_compositor ().get_window_actors ()) {
#endif
                track_window_actor (actor);
            }
        }

        private void on_window_created (Meta.Window window) {
            ensure_tracked (window, window.get_compositor_private () as Meta.WindowActor);
        }

        private void on_window_entered_monitor (int monitor_index, Meta.Window window) {
            TrackedWindow? tw = tracked.lookup (window);
            if (tw != null) {
                tw.sync ();
            }
        }

        private void on_window_group_child_added (Clutter.Actor child) {
            unowned Meta.WindowActor? wa = child as Meta.WindowActor;
            if (wa != null) {
                track_window_actor (wa);
            }
        }

        private void track_window_actor (Meta.WindowActor actor) {
            if (actor.is_destroyed ()) {
                return;
            }
            unowned Meta.Window? win = actor.get_meta_window ();
            if (win != null) {
                ensure_tracked (win, actor);
            }
        }

        private void ensure_tracked (Meta.Window window, Meta.WindowActor? actor) {
            TrackedWindow? existing = tracked.lookup (window);
            if (existing != null) {
                if (actor != null) {
                    existing.bind_window_actor (actor);
                }
                existing.sync ();
                return;
            }

            var tw = new TrackedWindow (window, display, config, this);
            if (actor != null) {
                tw.bind_window_actor (actor);
                tw.sync ();
            }
            tracked.insert (window, tw);
        }
    }
}
