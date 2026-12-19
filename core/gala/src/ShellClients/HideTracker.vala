/*
 * Copyright 2024 elementary, Inc. (https://elementary.io)
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Authored by: Leonhard Kargl <leo.kargl@proton.me>
 */

public class Gala.HideTracker : Object {
    private const int BARRIER_OFFSET = 50; // Allow hot corner trigger
    private const int UPDATE_TIMEOUT = 200;
    private const int HIDE_DELAY = 500;

    public signal void hide ();
    public signal void show ();

    public Meta.Display display { get; construct; }
    public unowned PanelWindow? panel { get; construct; }

    private static GLib.Settings behavior_settings;

    private bool hovered = false;

    private uint num_transients = 0;
    private bool has_transients { get { return num_transients > 0; } }

    private Barrier? barrier;

    private uint hide_timeout_id = 0;

    private ulong panel_unmanaging_id = 0;
    private ulong panel_anchor_id = 0;
    private ulong cursor_position_id = 0;
    private ulong window_created_id = 0;
    private ulong focus_window_id = 0;
    private ulong monitors_changed_id = 0;
    private ulong barrier_trigger_id = 0;
    private ulong wm_modal_changed_id = 0;
    private ulong grab_op_begin_id = 0;
    private ulong grab_op_end_id = 0;
    private GLib.HashTable<Meta.Window, ulong> transient_unmanaged_ids =
        new GLib.HashTable<Meta.Window, ulong> (direct_hash, direct_equal);
    private GLib.HashTable<Meta.Window, ulong> transient_unmanaging_ids =
        new GLib.HashTable<Meta.Window, ulong> (direct_hash, direct_equal);

    private bool in_grab_op = false;

    public HideTracker (Meta.Display display, PanelWindow panel) {
        Object (display: display, panel: panel);
    }

    static construct {
        behavior_settings = new GLib.Settings ("io.elementary.desktop.wm.behavior");
    }

    construct {
        panel_unmanaging_id = panel.window.unmanaging.connect_after (() => {
            cleanup ();
            panel = null;
        });

#if HAS_MUTTER48
        unowned var cursor_tracker = display.get_compositor ().get_backend ().get_cursor_tracker ();
#else
        unowned var cursor_tracker = display.get_cursor_tracker ();
#endif
        cursor_position_id = cursor_tracker.position_invalidated.connect (() => {
            if (panel == null || is_wm_modal () || in_grab_op) {
                return;
            }

            var has_pointer = is_pointer_over_panel ();

            // Do not re-open a panel that is hiding or hidden due to overlap simply because
            // the pointer brushed the retreating actor; require the edge barrier, transient, or focus.
            if (has_pointer && !hovered && panel.is_hiding_or_hidden ()) {
                return;
            }

            if (hovered != has_pointer) {
                hovered = has_pointer;
                check_trigger_conditions ();
            }
        });

        window_created_id = display.window_created.connect (on_window_created);
        focus_window_id = display.notify["focus-window"].connect (check_trigger_conditions);
        grab_op_begin_id = display.grab_op_begin.connect (on_grab_op_begin);
        grab_op_end_id = display.grab_op_end.connect (on_grab_op_end);

        if (panel.wm is WindowManagerGala) {
            wm_modal_changed_id = ((WindowManagerGala) panel.wm).modal_changed.connect (on_modal_changed);
        }

        panel_anchor_id = panel.notify["anchor"].connect (setup_barrier);

        unowned var monitor_manager = display.get_context ().get_backend ().get_monitor_manager ();
        monitors_changed_id = monitor_manager.monitors_changed.connect (() => {
            setup_barrier (); // Make sure barriers are still on the primary monitor
        });

        setup_barrier ();
    }

    ~HideTracker () {
        cleanup ();
    }

    private void cleanup () {
        reset_hide_timeout ();
        destroy_barrier ();

        transient_unmanaged_ids.foreach ((win, id) => {
            if (id != 0 && SignalHandler.is_connected (win, id)) {
                SignalHandler.disconnect (win, id);
            }
        });
        transient_unmanaged_ids.remove_all ();
        transient_unmanaging_ids.foreach ((win, id) => {
            if (id != 0 && SignalHandler.is_connected (win, id)) {
                SignalHandler.disconnect (win, id);
            }
        });
        transient_unmanaging_ids.remove_all ();
        num_transients = 0;

        if (panel != null) {
            if (wm_modal_changed_id != 0 && panel.wm != null) {
                SignalHandler.disconnect (panel.wm, wm_modal_changed_id);
                wm_modal_changed_id = 0;
            }

            if (panel_anchor_id != 0) {
                panel.disconnect (panel_anchor_id);
                panel_anchor_id = 0;
            }

            if (panel_unmanaging_id != 0) {
                panel.window.disconnect (panel_unmanaging_id);
                panel_unmanaging_id = 0;
            }
        }

        if (display != null) {
            if (cursor_position_id != 0) {
#if HAS_MUTTER48
                unowned var compositor = display.get_compositor ();
                if (compositor != null) {
                    compositor.get_backend ().get_cursor_tracker ().disconnect (cursor_position_id);
                }
#else
                display.get_cursor_tracker ().disconnect (cursor_position_id);
#endif
                cursor_position_id = 0;
            }

            if (window_created_id != 0) {
                display.disconnect (window_created_id);
                window_created_id = 0;
            }

            if (focus_window_id != 0) {
                display.disconnect (focus_window_id);
                focus_window_id = 0;
            }

            if (grab_op_begin_id != 0) {
                display.disconnect (grab_op_begin_id);
                grab_op_begin_id = 0;
            }

            if (grab_op_end_id != 0) {
                display.disconnect (grab_op_end_id);
                grab_op_end_id = 0;
            }

            if (monitors_changed_id != 0) {
                unowned var context = display.get_context ();
                if (context != null) {
                    context.get_backend ().get_monitor_manager ().disconnect (monitors_changed_id);
                }
                monitors_changed_id = 0;
            }
        }
    }

    private void destroy_barrier () {
        if (barrier != null) {
            if (barrier_trigger_id != 0) {
                barrier.disconnect (barrier_trigger_id);
                barrier_trigger_id = 0;
            }
            barrier = null;
        }
    }

    private bool is_wm_modal () {
        return panel != null && panel.wm != null && panel.wm.is_modal ();
    }

    private bool is_pointer_over_panel () {
        if (panel == null) {
            return false;
        }

        if (panel.window.has_pointer ()) {
            return true;
        }

        if (panel.is_user_revealed) {
#if HAS_MUTTER48
            unowned var cursor_tracker = display.get_compositor ().get_backend ().get_cursor_tracker ();
#else
            unowned var cursor_tracker = display.get_cursor_tracker ();
#endif
            Graphene.Point coords;
            Clutter.ModifierType mods;
            cursor_tracker.get_pointer (out coords, out mods);

            var rect = panel.get_custom_window_rect ();
            return coords.x >= rect.x && coords.x < rect.x + rect.width &&
                coords.y >= rect.y && coords.y < rect.y + rect.height;
        }

        return false;
    }

    private void on_modal_changed (bool is_modal) {
        if (panel == null) {
            return;
        }

        if (is_modal) {
            destroy_barrier ();
            reset_hide_timeout ();
            if (hovered) {
                hovered = false;
                if (!has_transients && !panel.window.has_focus ()) {
                    hide ();
                }
            }
        } else {
            if (!in_grab_op) {
                setup_barrier ();
            }
            hovered = is_pointer_over_panel () && !panel.is_hiding_or_hidden ();
            check_trigger_conditions ();
        }
    }

    private void on_grab_op_begin () {
        if (panel == null) {
            return;
        }

        in_grab_op = true;
        destroy_barrier ();
        reset_hide_timeout ();
        if (hovered) {
            hovered = false;
            if (!has_transients && !panel.window.has_focus ()) {
                hide ();
            }
        }
    }

    private void on_grab_op_end () {
        if (panel == null) {
            return;
        }

        in_grab_op = false;
        if (!is_wm_modal ()) {
            setup_barrier ();
            hovered = is_pointer_over_panel () && !panel.is_hiding_or_hidden ();
            check_trigger_conditions ();
        }
    }

    private static bool is_x11_dock_popup (Meta.Window panel_win, Meta.Window candidate) {
        if (candidate == panel_win || !candidate.is_override_redirect ()) {
            return false;
        }

        switch (candidate.window_type) {
            case Meta.WindowType.DOCK:
            case Meta.WindowType.TOOLTIP:
            case Meta.WindowType.DND:
            case Meta.WindowType.DESKTOP:
            case Meta.WindowType.NOTIFICATION:
                return false;
            default:
                break;
        }

        // Match X11 GdkX11Popup windows belonging to io.elementary.dock (which omit WM_TRANSIENT_FOR)
        unowned var panel_cls = panel_win.get_wm_class ();
        unowned var cand_cls = candidate.get_wm_class ();
        if (panel_cls != null && cand_cls != null && panel_cls.ascii_casecmp (cand_cls) == 0) {
            return true;
        }

        unowned var panel_id = panel_win.get_gtk_application_id ();
        unowned var cand_id = candidate.get_gtk_application_id ();
        if (panel_id != null && cand_id != null && panel_id.ascii_casecmp (cand_id) == 0) {
            return true;
        }

        return false;
    }

    private void untrack_transient (Meta.Window w) {
        bool was_tracked = false;
        if (transient_unmanaged_ids.contains (w)) {
            ulong id = transient_unmanaged_ids[w];
            transient_unmanaged_ids.remove (w);
            if (id != 0 && SignalHandler.is_connected (w, id)) {
                SignalHandler.disconnect (w, id);
            }
            was_tracked = true;
        }
        if (transient_unmanaging_ids.contains (w)) {
            ulong id = transient_unmanaging_ids[w];
            transient_unmanaging_ids.remove (w);
            if (id != 0 && SignalHandler.is_connected (w, id)) {
                SignalHandler.disconnect (w, id);
            }
            was_tracked = true;
        }
        if (was_tracked) {
            num_transients = (uint) transient_unmanaged_ids.size ();
            check_trigger_conditions ();
        }
    }

    private void on_window_created (Meta.Window new_window) {
        InternalUtils.wait_for_window_actor (new_window, (new_window_actor) => {
            if (panel == null) {
                return;
            }

            unowned var transient_win = new_window_actor.meta_window;
            bool is_transient = panel.window.is_ancestor_of_transient (transient_win) ||
                (panel.anchor == BOTTOM && is_x11_dock_popup (panel.window, transient_win));
            if (!is_transient) {
                return;
            }

            if (transient_unmanaged_ids.contains (transient_win)) {
                return;
            }

            ulong unmanaged_id = transient_win.unmanaged.connect ((w) => {
                untrack_transient (w);
            });
            ulong unmanaging_id = transient_win.unmanaging.connect ((w) => {
                untrack_transient (w);
            });
            transient_unmanaged_ids[transient_win] = unmanaged_id;
            transient_unmanaging_ids[transient_win] = unmanaging_id;
            num_transients = (uint) transient_unmanaged_ids.size ();
            check_trigger_conditions ();
        });
    }

    private void check_trigger_conditions () {
        if (panel == null || is_wm_modal ()) {
            return;
        }

        if (hovered || has_transients || panel.window.has_focus ()) {
            trigger_show ();
        } else {
            trigger_hide ();
        }
    }

    private void trigger_hide () {
        if (hide_timeout_id != 0) {
            /* Hide is already queued */
            return;
        }

        hide_timeout_id = Timeout.add_once (HIDE_DELAY, () => {
            hide ();
            hide_timeout_id = 0;
        });
    }

    private void reset_hide_timeout () {
        if (hide_timeout_id != 0) {
            Source.remove (hide_timeout_id);
            hide_timeout_id = 0;
        }
    }

    private void trigger_show () {
        reset_hide_timeout ();
        show ();
    }

    private void setup_barrier () {
        destroy_barrier ();

        if (panel == null || is_wm_modal () || in_grab_op) {
            return;
        }

        var monitor_geom = display.get_monitor_geometry (display.get_primary_monitor ());
        var scale = Utils.get_ui_scaling_factor (display, display.get_primary_monitor ());
        var offset = Utils.scale_to_int (BARRIER_OFFSET, scale);

        switch (panel.anchor) {
            case TOP:
                setup_barrier_top (monitor_geom, offset);
                break;

            case BOTTOM:
                setup_barrier_bottom (monitor_geom, offset);
                break;

            default:
                warning ("Barrier side not supported yet");
                break;
        }
    }

    private void setup_barrier_top (Mtk.Rectangle monitor_geom, int offset) {
        barrier = new Barrier (
            display.get_context ().get_backend (),
            monitor_geom.x + offset,
            monitor_geom.y,
            monitor_geom.x + monitor_geom.width - offset,
            monitor_geom.y,
            POSITIVE_Y,
            2.0,
            2.0,
            int.MAX,
            int.MAX
        );

        barrier_trigger_id = barrier.trigger.connect (on_barrier_triggered);
    }

    private void setup_barrier_bottom (Mtk.Rectangle monitor_geom, int offset) {
        barrier = new Barrier (
            display.get_context ().get_backend (),
            monitor_geom.x + offset,
            monitor_geom.y + monitor_geom.height,
            monitor_geom.x + monitor_geom.width - offset,
            monitor_geom.y + monitor_geom.height,
            NEGATIVE_Y,
            2.0,
            2.0,
            int.MAX,
            int.MAX
        );

        barrier_trigger_id = barrier.trigger.connect (on_barrier_triggered);
    }

    private void on_barrier_triggered () {
        // Showing panels in fullscreen is broken in X11
        if (InternalUtils.get_x11_in_fullscreen (display) || panel == null || is_wm_modal () || in_grab_op) {
            return;
        }

        var panel_monitor = panel.window.get_monitor ();
        unowned var focus_window = display.focus_window;
        var focused_fullscreen = focus_window != null &&
            focus_window.fullscreen &&
            focus_window.get_monitor () == panel_monitor;

        if (!focused_fullscreen ||
            behavior_settings.get_boolean ("enable-hotcorners-in-fullscreen")
        ) {
            trigger_show ();
            // This handles the case that the user triggered the barrier but never hovered
            // the panel e.g. when triggering the barrier at a point where the dock doesnt
            // reach. In that case once the pointer is moved it'll recheck the hovered state.
            hovered = true;
        }
    }
}
