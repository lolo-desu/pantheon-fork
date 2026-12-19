/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2023-2025 elementary, Inc. (https://elementary.io)
 */

 public class Dock.ItemManager : Gtk.Box {
    private static Settings settings;

    private static GLib.Once<ItemManager> instance;
    public static unowned ItemManager get_default () {
        return instance.once (() => { return new ItemManager (); });
    }

    private const double MAX_SCALE_DELTA = 0.16;      // Subtle 1.16x peak micro-zoom
    private const double MAX_LIFT_PX = 4.0;           // Clean upward lift off dock shelf
    private const double MAX_BREATH_RATIO = 0.075;    // ~3.6px outward breathing at 48px icons
    private const double MAX_BREATH_CAP_PX = 5.0;     // Hard cap so outer dock edges never clip
    private const double WAVE_RADIUS_SLOTS = 2.15;    // Smooth raised-cosine bell (~2.15 slots/side)
    private const double BREATH_RADIUS_SLOTS = 3.4;   // Smooth C1 localized anti-crowding radius
    private const double PRESS_SCALE_DIP = 0.08;      // 0.92x relative keycap dip on primary press
    private const double PRESS_DROP_PX = 1.5;         // +1.5px downward keycap press travel
    private const double OMEGA_ENTER = 36.0;          // rad/s, critically damped dock enter/exit
    private const double OMEGA_WAVE = 28.0;           // rad/s, critically damped (~120ms) tracking
    private const double OMEGA_PRESS = 45.0;          // rad/s, critically damped (~75ms) keycap press
    private const double SCALE_EPS = 2e-4;
    private const double PX_EPS = 0.01;
    private const double UNIT_EPS = 5e-4;

    public Launcher? added_launcher { get; set; default = null; }

    private ItemGroup app_group;
    private Gtk.Separator unpinned_separator;
    private ItemGroup unpinned_group;
    private ItemGroup background_group;
    private DynamicWorkspaceIcon dynamic_workspace_item;

#if WORKSPACE_SWITCHER
    private ItemGroup workspace_group;
    private Gtk.Separator separator;
#endif

    private bool pointer_inside = false;
    private double pointer_x = 0.0;
    private double enter_amount = 0.0;
    private double enter_vel = 0.0;
    private uint zoom_tick_id = 0;
    private int64 last_tick_time_us = 0;

    static construct {
        settings = new Settings ("io.elementary.dock");
    }

    construct {
        unowned var app_sys = AppSystem.get_default ();
        app_group = new ItemGroup (app_sys.pinned_apps, (obj) => new Launcher ((App) obj));
        unpinned_group = new ItemGroup (app_sys.unpinned_apps, (obj) => new Launcher ((App) obj));

        unpinned_separator = new Gtk.Separator (VERTICAL) {
            valign = START,
            margin_top = Launcher.PADDING,
            visible = false,
        };
        settings.bind ("icon-size", unpinned_separator, "height-request", GET);

        app_sys.pinned_apps.items_changed.connect (update_unpinned_separator);
        app_sys.unpinned_apps.items_changed.connect (update_unpinned_separator);
        update_unpinned_separator ();

        var background_item = new BackgroundItem ();
        background_group = new ItemGroup (background_item.group_model, (obj) => (BackgroundItem) obj);

#if WORKSPACE_SWITCHER
        workspace_group = new ItemGroup (WorkspaceSystem.get_default ().workspaces, (obj) => new WorkspaceIconGroup ((Workspace) obj));
        dynamic_workspace_item = new DynamicWorkspaceIcon ();

        separator = new Gtk.Separator (VERTICAL) {
            valign = START,
            margin_top = Launcher.PADDING,
        };
        settings.bind ("icon-size", separator, "height-request", GET);
#endif

        append (app_group);
        append (unpinned_separator);
        append (unpinned_group);
        append (background_group);
#if WORKSPACE_SWITCHER
        append (separator);
        append (workspace_group);
        append (dynamic_workspace_item);
#endif
        overflow = VISIBLE;

        var zoom_motion = new Gtk.EventControllerMotion () {
            propagation_phase = CAPTURE
        };
        zoom_motion.enter.connect ((x, y) => {
            pointer_x = x;
            pointer_inside = true;
            wake_zoom_animation ();
        });
        zoom_motion.motion.connect ((x, y) => {
            pointer_x = x;
            pointer_inside = true;
            wake_zoom_animation ();
        });
        zoom_motion.leave.connect (() => {
            pointer_inside = false;
            wake_zoom_animation ();
        });
        add_controller (zoom_motion);

        DockSettings.get_default ().notify["dock-hover-zoom"].connect (wake_zoom_animation);
        settings.changed["icon-size"].connect (wake_zoom_animation);

        unowned var gtk_settings = Gtk.Settings.get_default ();
        if (gtk_settings != null) {
            gtk_settings.notify["gtk-enable-animations"].connect (() => {
                if (!animations_enabled ()) {
                    stop_zoom_tick ();
                    enter_amount = 0.0;
                    enter_vel = 0.0;
                    reset_all_zoom_items ();
                } else {
                    wake_zoom_animation ();
                }
            });
        }

        unmap.connect (() => {
            stop_zoom_tick ();
            pointer_inside = false;
            enter_amount = 0.0;
            enter_vel = 0.0;
            reset_all_zoom_items ();
        });

        var drop_target_file = new Gtk.DropTarget (typeof (File), COPY) {
            preload = true
        };
        add_controller (drop_target_file);

        double drop_x, drop_y;
        drop_target_file.enter.connect ((x, y) => {
            drop_x = x;
            drop_y = y;
            return COPY;
        });

        drop_target_file.notify["value"].connect (() => {
            if (drop_target_file.get_value () == null) {
                return;
            }

            if (drop_target_file.get_value ().get_object () == null) {
                return;
            }

            if (!(drop_target_file.get_value ().get_object () is File)) {
                return;
            }

            var file = (File) drop_target_file.get_value ().get_object ();
            var app_info = new DesktopAppInfo.from_filename (file.get_path ());

            if (app_info == null) {
                return;
            }

            var app_system = AppSystem.get_default ();

            var app = app_system.get_app (app_info.get_id ());
            if (app != null) {
                app.pinned = true;
                drop_target_file.reject ();
                return;
            }

            app = app_system.add_app_for_id (app_info.get_id ());

            for (var child = app_group.get_first_child (); child != null; child = child.get_next_sibling ()) {
                if (child is Launcher && child.app == app) {
                    added_launcher = (Launcher) child;
                    added_launcher.moving = true;
                    break;
                }
            }
        });

        BaseItem? current_base_item = null;
        drop_target_file.motion.connect ((x, y) => {
            if (added_launcher == null) {
                current_base_item = null;
                return COPY;
            }

            var base_item = (BaseItem) pick (x, y, DEFAULT).get_ancestor (typeof (BaseItem));
            if (base_item == current_base_item) {
                return COPY;
            }

            current_base_item = base_item;

            if (base_item != null) {
                Graphene.Point translated;
                compute_point (base_item, { (float) x, (float) y}, out translated);
                base_item.calculate_dnd_move (added_launcher, translated.x, translated.y);
            }

            return COPY;
        });

        drop_target_file.leave.connect (() => {
            current_base_item = null;

            if (added_launcher != null) {
                //Without idle it crashes when the cursor is above the launcher
                Idle.add (() => {
                    added_launcher.app.pinned = false;
                    added_launcher = null;
                    return Source.REMOVE;
                });
            }
        });

        drop_target_file.drop.connect (() => {
            if (added_launcher != null) {
                added_launcher.moving = false;
                added_launcher = null;
                return true;
            }
            return false;
        });

        map.connect (() => {
            AppSystem.get_default ().load.begin ();
            background_item.load ();
#if WORKSPACE_SWITCHER
            WorkspaceSystem.get_default ().load.begin ();
#endif
        });
    }

    private void update_unpinned_separator () {
        unowned var app_sys = AppSystem.get_default ();
        unpinned_separator.visible = (app_sys.pinned_apps.get_n_items () > 0 && app_sys.unpinned_apps.get_n_items () > 0);
    }

    public void move_launcher_after (BaseItem source, int target_index) {
        if (source is Launcher) {
            var launcher = (Launcher) source;
            if (!launcher.edit_drag_mode && source != added_launcher) {
                return;
            }
            AppSystem.get_default ().reorder_app (launcher.app, target_index);
        } else if (source is WorkspaceIconGroup) {
            WorkspaceSystem.get_default ().reorder_workspace (source.workspace, target_index);
        } else {
            warning ("Tried to move neither launcher nor icon group");
        }
    }

    public void launch (uint index) {
        if (index < 1 || index > AppSystem.get_default ().apps.get_n_items ()) {
            return;
        }

        var context = Gdk.Display.get_default ().get_app_launch_context ();
        var app = (App) AppSystem.get_default ().apps.get_item (index - 1);
        app.launch (context);
    }

    public static int get_launcher_size () {
        return settings.get_int ("icon-size") + Launcher.PADDING * 2;
    }

    private static bool animations_enabled () {
        unowned var gtk_settings = Gtk.Settings.get_default ();
        return gtk_settings == null || gtk_settings.gtk_enable_animations;
    }

    public void wake_zoom_animation () {
        if (!get_mapped ()) {
            return;
        }

        if (!animations_enabled ()) {
            stop_zoom_tick ();
            enter_amount = 0.0;
            enter_vel = 0.0;
            reset_all_zoom_items ();
            return;
        }

        if (zoom_tick_id == 0) {
            last_tick_time_us = 0;
            zoom_tick_id = add_tick_callback (on_zoom_tick);
        }
    }

    private void stop_zoom_tick () {
        if (zoom_tick_id != 0) {
            remove_tick_callback (zoom_tick_id);
            zoom_tick_id = 0;
        }
        last_tick_time_us = 0;
    }

    private void collect_all_items (GenericArray<BaseItem> items) {
        if (app_group != null) {
            uint n = app_group.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var item = app_group.get_item_at (i);
                if (item != null) {
                    items.add (item);
                }
            }
        }

        if (unpinned_group != null) {
            uint n = unpinned_group.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var item = unpinned_group.get_item_at (i);
                if (item != null) {
                    items.add (item);
                }
            }
        }

        if (background_group != null) {
            uint n = background_group.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var item = background_group.get_item_at (i);
                if (item != null) {
                    items.add (item);
                }
            }
        }

#if WORKSPACE_SWITCHER
        if (workspace_group != null) {
            uint n = workspace_group.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var item = workspace_group.get_item_at (i);
                if (item != null) {
                    items.add (item);
                }
            }
        }

        if (dynamic_workspace_item != null) {
            items.add (dynamic_workspace_item);
        }
#endif
    }

    private void reset_all_zoom_items () {
        var items = new GenericArray<BaseItem> ();
        collect_all_items (items);
        for (uint i = 0; i < items.length; i++) {
            items[i].reset_zoom_state ();
        }
    }

    private bool is_wave_suppressed (GenericArray<BaseItem> items) {
        if (!animations_enabled () || !DockSettings.get_default ().dock_hover_zoom || added_launcher != null) {
            return true;
        }

        for (uint i = 0; i < items.length; i++) {
            var item = items[i];
            if (item.moving || item.has_open_popover_menu ()) {
                return true;
            }
        }

        return false;
    }

    private static bool step_critically_damped (
        ref double value,
        ref double velocity,
        double target,
        double omega,
        double dt,
        double exp_term,
        double pos_eps
    ) {
        double vel_eps = pos_eps * omega;
        double d0 = value - target;
        if (Math.fabs (d0) <= pos_eps && Math.fabs (velocity) <= vel_eps) {
            value = target;
            velocity = 0.0;
            return false;
        }

        double c2 = velocity + omega * d0;
        value = target + (d0 + c2 * dt) * exp_term;
        velocity = (velocity - c2 * omega * dt) * exp_term;

        if (Math.fabs (value - target) <= pos_eps && Math.fabs (velocity) <= vel_eps) {
            value = target;
            velocity = 0.0;
            return false;
        }

        return true;
    }

    private bool on_zoom_tick (Gtk.Widget widget, Gdk.FrameClock frame_clock) {
        int64 now_us = frame_clock.get_frame_time ();
        double dt = (last_tick_time_us > 0)
            ? (double) (now_us - last_tick_time_us) / 1000000.0
            : (1.0 / 120.0);
        dt = dt.clamp (0.001, 0.033);
        last_tick_time_us = now_us;

        var items = new GenericArray<BaseItem> ();
        collect_all_items (items);

        if (!animations_enabled ()) {
            enter_amount = 0.0;
            enter_vel = 0.0;
            reset_all_zoom_items ();
            zoom_tick_id = 0;
            last_tick_time_us = 0;
            return Source.REMOVE;
        }

        bool enabled = DockSettings.get_default ().dock_hover_zoom;
        bool wave_active = pointer_inside && !is_wave_suppressed (items);

        double exp_enter = Math.exp (-OMEGA_ENTER * dt);
        double exp_wave = Math.exp (-OMEGA_WAVE * dt);
        double exp_press = Math.exp (-OMEGA_PRESS * dt);

        bool still_animating = step_critically_damped (
            ref enter_amount,
            ref enter_vel,
            wave_active ? 1.0 : 0.0,
            OMEGA_ENTER,
            dt,
            exp_enter,
            UNIT_EPS
        );

        double icon_size = (double) settings.get_int ("icon-size");
        double slot_pitch = (double) get_launcher_size ();
        double wave_radius = WAVE_RADIUS_SLOTS * slot_pitch;
        double breath_radius = BREATH_RADIUS_SLOTS * slot_pitch;
        double max_breath_px = double.min (MAX_BREATH_CAP_PX, icon_size * MAX_BREATH_RATIO);

        for (uint i = 0; i < items.length; i++) {
            var item = items[i];

            double press_target = (enabled && item.zoom_pressed && !item.moving && item.visible) ? 1.0 : 0.0;
            if (step_critically_damped (
                ref item.zoom_press,
                ref item.zoom_press_vel,
                press_target,
                OMEGA_PRESS,
                dt,
                exp_press,
                UNIT_EPS
            )) {
                still_animating = true;
            }

            double target_scale = 1.0;
            double target_tx = 0.0;
            double target_ty = 0.0;

            if (enter_amount > 1e-4 && item.visible && item.get_mapped () && !item.moving) {
                Graphene.Rect bounds;
                if (item.compute_bounds (this, out bounds) && bounds.get_width () > 0.0f) {
                    double cx = bounds.get_x () + bounds.get_width () * 0.5;
                    double dx = cx - pointer_x;
                    double dist = Math.fabs (dx);

                    if (dist < wave_radius) {
                        double w = 0.5 * (1.0 + Math.cos (Math.PI * dist / wave_radius));
                        target_scale = 1.0 + enter_amount * MAX_SCALE_DELTA * w;
                        target_ty = -enter_amount * MAX_LIFT_PX * w;
                    }

                    if (dist < breath_radius && breath_radius > 0.0) {
                        // C1-continuous localized outward breathing: 6.75 * t * (1 - t)^2 peaks at 1.0 at t=1/3 (~1 slot)
                        double t = dist / breath_radius;
                        double one_minus_t = 1.0 - t;
                        double signed_t = dx / breath_radius;
                        target_tx = enter_amount * max_breath_px * 6.75 * signed_t * one_minus_t * one_minus_t;
                    }
                }
            }

            if (step_critically_damped (
                ref item.zoom_scale,
                ref item.zoom_scale_vel,
                target_scale,
                OMEGA_WAVE,
                dt,
                exp_wave,
                SCALE_EPS
            )) {
                still_animating = true;
            }

            if (step_critically_damped (
                ref item.zoom_tx,
                ref item.zoom_tx_vel,
                target_tx,
                OMEGA_WAVE,
                dt,
                exp_wave,
                PX_EPS
            )) {
                still_animating = true;
            }

            if (step_critically_damped (
                ref item.zoom_ty,
                ref item.zoom_ty_vel,
                target_ty,
                OMEGA_WAVE,
                dt,
                exp_wave,
                PX_EPS
            )) {
                still_animating = true;
            }

            double render_scale = item.zoom_scale * (1.0 - PRESS_SCALE_DIP * item.zoom_press);
            double render_ty = item.zoom_ty + PRESS_DROP_PX * item.zoom_press;
            item.apply_zoom_transform (render_scale, item.zoom_tx, render_ty);
        }

        if (!still_animating) {
            zoom_tick_id = 0;
            last_tick_time_us = 0;
            return Source.REMOVE;
        }

        return Source.CONTINUE;
    }
}
