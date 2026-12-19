/*
 * Copyright (c) 2011-2015 Wingpanel Developers (http://launchpad.net/wingpanel)
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public
 * License as published by the Free Software Foundation; either
 * version 2 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * General Public License for more details.
 *
 * You should have received a copy of the GNU General Public
 * License along with this program; if not, write to the
 * Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
 * Boston, MA 02110-1301 USA.
 */

public class Wingpanel.PanelWindow : Gtk.Window {
    public Services.PopoverManager popover_manager;

    private Widgets.Panel panel;
    private int panel_height;

    private Pantheon.Desktop.Shell? desktop_shell;
    private Pantheon.Desktop.Panel? desktop_panel;
    private bool panel_was_focused = false;
    private Gdk.Monitor? tracked_monitor = null;
    private ulong monitor_geometry_id = 0;
    private ulong monitor_scale_id = 0;
    private ulong monitor_scale_factor_id = 0;
    private ulong monitor_invalidate_id = 0;
    private GLib.ListModel? monitors_model = null;
    private ulong monitors_changed_id = 0;
    private uint dimension_retry_id = 0;
    private uint dimension_retry_count = 0;

    public PanelWindow (Gtk.Application application) {
        Object (
            application: application,
            decorated: false,
            resizable: false,
            vexpand: false
        );

        var app_provider = new Gtk.CssProvider ();
        app_provider.load_from_resource ("io/elementary/wingpanel/Application.css");
        Gtk.StyleContext.add_provider_for_display (Gdk.Display.get_default (), app_provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);


        popover_manager = new Services.PopoverManager ();

        panel = new Widgets.Panel (popover_manager);
        panel.realize.connect (on_realize);

        var cycle_action = new SimpleAction ("cycle", null);
        cycle_action.activate.connect (() => panel.cycle (true));

        var cycle_back_action = new SimpleAction ("cycle-back", null);
        cycle_back_action.activate.connect (() => panel.cycle (false));

        application.add_action (cycle_action);
        application.add_action (cycle_back_action);
        application.set_accels_for_action ("app.cycle", {"<Control>Tab"});
        application.set_accels_for_action ("app.cycle-back", {"<Control><Shift>Tab"});

        child = panel;
        remove_css_class (Granite.STYLE_CLASS_BACKGROUND);

        popover_manager.notify["indicator-open"].connect (() => {
            if (!popover_manager.indicator_open) {
                panel_was_focused = false;
                Services.BackgroundManager.get_default ().restore_window ();
                return;
            } else {
                unowned var surface = get_surface ();
                panel_was_focused = (surface is Gdk.Toplevel) && (Gdk.ToplevelState.FOCUSED in ((Gdk.Toplevel) surface).state);
                Services.BackgroundManager.get_default ().remember_window ();

                desktop_panel?.focus ();
            }
        });

        notify["scale-factor"].connect (on_scale_changed);
    }

    public override void dispose () {
        cancel_dimension_retry ();
        disconnect_tracked_monitor ();
        if (monitors_model != null && monitors_changed_id != 0) {
            monitors_model.disconnect (monitors_changed_id);
            monitors_changed_id = 0;
            monitors_model = null;
        }
        base.dispose ();
    }

    private void on_realize () {
        unowned var surface = get_surface ();
        if (surface != null) {
            surface.enter_monitor.connect (on_enter_monitor);
            surface.leave_monitor.connect (on_leave_monitor);
            if (surface is Gdk.Toplevel) {
                surface.notify["state"].connect (on_toplevel_state_changed);
            }
        }

        unowned var display = get_display ();
        if (display != null && monitors_model == null) {
            monitors_model = display.get_monitors ();
            monitors_changed_id = monitors_model.items_changed.connect (on_monitors_changed);
        }

        update_panel_dimensions ();
        Services.BackgroundManager.initialize (panel_height);

        if (Gdk.Display.get_default () is Gdk.Wayland.Display) {
            init_wl ();
        } else {
            init_x ();
        }
    }

    private void disconnect_tracked_monitor () {
        if (tracked_monitor != null) {
            if (monitor_geometry_id != 0) {
                tracked_monitor.disconnect (monitor_geometry_id);
                monitor_geometry_id = 0;
            }
            if (monitor_scale_id != 0) {
                tracked_monitor.disconnect (monitor_scale_id);
                monitor_scale_id = 0;
            }
            if (monitor_scale_factor_id != 0) {
                tracked_monitor.disconnect (monitor_scale_factor_id);
                monitor_scale_factor_id = 0;
            }
            if (monitor_invalidate_id != 0) {
                tracked_monitor.disconnect (monitor_invalidate_id);
                monitor_invalidate_id = 0;
            }
            tracked_monitor = null;
        }
    }

    private void watch_monitor (Gdk.Monitor new_monitor) {
        if (tracked_monitor == new_monitor) {
            return;
        }

        disconnect_tracked_monitor ();
        tracked_monitor = new_monitor;
        monitor_geometry_id = new_monitor.notify["geometry"].connect (() => update_panel_dimensions ());
        monitor_scale_id = new_monitor.notify["scale"].connect (() => update_panel_dimensions ());
        monitor_scale_factor_id = new_monitor.notify["scale-factor"].connect (() => update_panel_dimensions ());
        monitor_invalidate_id = new_monitor.invalidate.connect (() => {
            disconnect_tracked_monitor ();
            schedule_dimension_update ();
        });
    }

    private void cancel_dimension_retry () {
        if (dimension_retry_id != 0) {
            Source.remove (dimension_retry_id);
            dimension_retry_id = 0;
        }
        dimension_retry_count = 0;
    }

    private void schedule_dimension_update () {
        if (dimension_retry_id != 0) {
            return;
        }

        dimension_retry_count = 0;
        dimension_retry_id = Timeout.add (100, () => {
            dimension_retry_count++;
            if (try_update_panel_dimensions () || dimension_retry_count >= 15) {
                dimension_retry_id = 0;
                return Source.REMOVE;
            }
            return Source.CONTINUE;
        });
    }

    private void on_enter_monitor (Gdk.Monitor new_monitor) {
        watch_monitor (new_monitor);
        update_panel_dimensions ();
        queue_resize ();
    }

    private void on_leave_monitor (Gdk.Monitor old_monitor) {
        if (tracked_monitor == old_monitor) {
            disconnect_tracked_monitor ();
        }
        schedule_dimension_update ();
    }

    private void on_monitors_changed (uint position, uint removed, uint added) {
        if (!try_update_panel_dimensions ()) {
            schedule_dimension_update ();
        }
    }

    private void on_toplevel_state_changed (Object obj, ParamSpec pspec) {
        if (!(obj is Gdk.Toplevel)) {
            return;
        }
        unowned var toplevel = (Gdk.Toplevel) obj;
        if (Gdk.ToplevelState.FOCUSED in toplevel.state) {
            panel_was_focused = true;
        } else if (panel_was_focused) {
            panel_was_focused = false;
            popover_manager.current_indicator = null;
        }
    }

    private void update_panel_dimensions () {
        if (!try_update_panel_dimensions ()) {
            schedule_dimension_update ();
        }
    }

    private bool try_update_panel_dimensions () {
        panel_height = panel.get_height ();

        unowned var display = get_display ();
        unowned var surface = get_surface ();
        if (display == null || surface == null) {
            return false;
        }

        // Prefer the surface's current monitor because Gala keeps us on the primary one.
        // During output hotplug / virtual display switching, get_monitor_at_surface() can
        // transiently return null; never call get_geometry() on null or reset width to 0,
        // which would collapse and horizontally center the panel.
        Gdk.Monitor? monitor = display.get_monitor_at_surface (surface);
        bool exact_surface_monitor = false;
        if (monitor != null && monitor.is_valid ()) {
            watch_monitor (monitor);
            exact_surface_monitor = true;
        } else if (tracked_monitor != null && tracked_monitor.is_valid ()) {
            monitor = tracked_monitor;
        } else {
            var monitors = display.get_monitors ();
            uint n_monitors = monitors.get_n_items ();
            if (n_monitors == 1 || width_request <= 0) {
                for (uint i = 0; i < n_monitors; i++) {
                    var candidate = monitors.get_item (i) as Gdk.Monitor;
                    if (candidate != null && candidate.is_valid () && candidate.get_geometry ().width > 0) {
                        monitor = candidate;
                        break;
                    }
                }
            }
        }

        if (monitor == null || !monitor.is_valid ()) {
            return false;
        }

        var monitor_dimensions = monitor.get_geometry ();
        if (monitor_dimensions.width <= 0) {
            return false;
        }

        if (!Services.DisplayConfig.is_logical_layout () && display is Gdk.Wayland.Display) {
            int sf = get_scale_factor ();
            if (sf > 0) {
                monitor_dimensions.width /= sf;
                monitor_dimensions.height /= sf;
                monitor_dimensions.x /= sf;
                monitor_dimensions.y /= sf;
            }
        }

        if (monitor_dimensions.width <= 0) {
            return false;
        }

        this.set_size_request (monitor_dimensions.width, -1);
        if (exact_surface_monitor) {
            cancel_dimension_retry ();
        }
        return exact_surface_monitor;
    }

    public void toggle_indicator (string name) {
        popover_manager.toggle_popover_visible (name);
    }

    private void on_scale_changed () {
        if (desktop_panel != null) {
            desktop_panel.set_size (-1, get_actual_height ());
        } else {
            init_x ();
        }

        update_panel_dimensions ();
    }

    private int get_actual_height () {
        if (!Services.DisplayConfig.is_logical_layout ()) {
            return get_allocated_height () * get_scale_factor ();
        }

        return get_allocated_height ();
    }

    private void init_x () {
        var display = Gdk.Display.get_default ();
        if (display is Gdk.X11.Display) {
            unowned var xdisplay = ((Gdk.X11.Display) display).get_xdisplay ();

            var window = ((Gdk.X11.Surface) get_surface ()).get_xid ();

            var prop = xdisplay.intern_atom ("_MUTTER_HINTS", false);

            var value = "anchor=4:hide-mode=0";

            xdisplay.change_property (window, prop, X.XA_STRING, 8, 0, (uchar[]) value, value.length);

            Idle.add_once (update_panel_dimensions); // Update again since we now can be 100% sure that we are on the primary monitor
        }
    }

    public void registry_handle_global (Wl.Registry wl_registry, uint32 name, string @interface, uint32 version) {
        if (@interface == "io_elementary_pantheon_shell_v1") {
            desktop_shell = wl_registry.bind<Pantheon.Desktop.Shell> (name, ref Pantheon.Desktop.Shell.iface, uint32.min (version, 1));
            unowned var window = get_surface ();
            if (window is Gdk.Wayland.Surface) {
                unowned var wl_surface = ((Gdk.Wayland.Surface) window).get_wl_surface ();
                desktop_panel = desktop_shell.get_panel (wl_surface);
                desktop_panel.set_anchor (TOP);
                desktop_panel.set_hide_mode (NEVER);

                Idle.add_once (update_panel_dimensions); // Update again since we now can be 100% sure that we are on the primary monitor
            }
        }
    }

    private static Wl.RegistryListener registry_listener;
    private void init_wl () {
        registry_listener.global = registry_handle_global;
        unowned var display = Gdk.Display.get_default ();
        if (display is Gdk.Wayland.Display) {
            unowned var wl_display = ((Gdk.Wayland.Display) display).get_wl_display ();
            var wl_registry = wl_display.get_registry ();
            wl_registry.add_listener (
                registry_listener,
                this
            );

            if (wl_display.roundtrip () < 0) {
                return;
            }
        }
    }
}
