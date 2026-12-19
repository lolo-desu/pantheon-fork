/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2022-2025 elementary, Inc. (https://elementary.io)
 */

public class Dock.MainWindow : Gtk.ApplicationWindow {
    private class Container : Gtk.Widget {
        class construct {
            set_css_name ("dock");
        }

        construct {
            vexpand = true;
        }
    }

    // Matches top margin in Launcher.css
    private const int TOP_MARGIN = 64;

    private Settings transparency_settings;
    private static Settings settings = new Settings ("io.elementary.dock");

    private Pantheon.Desktop.Shell? desktop_shell;
    private Pantheon.Desktop.Panel? panel;

    private WindowDragManager window_drag_manager;
    private bool initialized_blur = false;
    private int border_radius = 0;

    public Gdk.ModifierType live_modifiers { get; private set; default = 0; }

    internal void sync_live_modifiers (Gdk.ModifierType state) {
        live_modifiers = state;
    }

    private static Gdk.ModifierType modifier_mask_for_keyval (uint keyval) {
        switch (keyval) {
            case Gdk.Key.Control_L:
            case Gdk.Key.Control_R:
                return Gdk.ModifierType.CONTROL_MASK;
            case Gdk.Key.Shift_L:
            case Gdk.Key.Shift_R:
                return Gdk.ModifierType.SHIFT_MASK;
            case Gdk.Key.Alt_L:
            case Gdk.Key.Alt_R:
            case Gdk.Key.Meta_L:
            case Gdk.Key.Meta_R:
                return Gdk.ModifierType.ALT_MASK;
            default:
                return 0;
        }
    }

    class construct {
        set_css_name ("dock-window");
    }

    construct {
        overflow = VISIBLE;
        resizable = false;
        titlebar = new Gtk.Label ("") { visible = false };

        var dock_box = new Gtk.Box (VERTICAL, 0);
        dock_box.append (new Container ());
        dock_box.append (new BottomMargin ());

        unowned var launcher_manager = ItemManager.get_default ();

        // Don't clip launchers to dock background https://github.com/elementary/dock/issues/275
        var overlay = new Gtk.Overlay () {
            child = dock_box
        };
        overlay.add_overlay (launcher_manager);

        var size_group = new Gtk.SizeGroup (Gtk.SizeGroupMode.BOTH);
        size_group.add_widget (dock_box);
        size_group.add_widget (launcher_manager);

        child = overlay;

        remove_css_class ("background");

        // Fixes DnD reordering of launchers failing on a very small line between two launchers
        var drop_target_launcher = new Gtk.DropTarget (typeof (Launcher), Gdk.DragAction.MOVE | Gdk.DragAction.COPY) {
            preload = true
        };
        drop_target_launcher.enter.connect ((x, y) => {
            var val = drop_target_launcher.get_value ();
            if (val != null) {
                var launcher = val.get_object () as Launcher;
                if (launcher != null) {
                    if (!launcher.edit_drag_mode && (live_modifiers & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK | Gdk.ModifierType.ALT_MASK)) != 0) {
                        launcher.promote_to_edit_drag_mode ();
                    }
                    if (!launcher.edit_drag_mode) {
                        return (Gdk.DragAction) 0;
                    }
                }
            }
            var drop = drop_target_launcher.get_current_drop ();
            if (drop != null && (drop.get_actions () & Gdk.DragAction.MOVE) == 0 && (drop.get_actions () & Gdk.DragAction.COPY) != 0) {
                return Gdk.DragAction.COPY;
            }
            return Gdk.DragAction.MOVE;
        });
        drop_target_launcher.motion.connect ((x, y) => {
            var val = drop_target_launcher.get_value ();
            if (val != null) {
                var launcher = val.get_object () as Launcher;
                if (launcher != null) {
                    if (!launcher.edit_drag_mode && (live_modifiers & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK | Gdk.ModifierType.ALT_MASK)) != 0) {
                        launcher.promote_to_edit_drag_mode ();
                    }
                    if (!launcher.edit_drag_mode) {
                        return (Gdk.DragAction) 0;
                    }
                }
            }
            var drop = drop_target_launcher.get_current_drop ();
            if (drop != null && (drop.get_actions () & Gdk.DragAction.MOVE) == 0 && (drop.get_actions () & Gdk.DragAction.COPY) != 0) {
                return Gdk.DragAction.COPY;
            }
            return Gdk.DragAction.MOVE;
        });
        drop_target_launcher.drop.connect ((val, x, y) => {
            var launcher = val.get_object () as Launcher;
            if (launcher != null && !launcher.edit_drag_mode) {
                return false;
            }
            return true;
        });
        launcher_manager.add_controller (drop_target_launcher);

        launcher_manager.realize.connect (init_panel);

        settings.changed["autohide-mode"].connect (() => {
            if (panel != null) {
                panel.set_hide_mode (settings.get_enum ("autohide-mode"));
            } else {
                update_panel_x11 ();
            }
        });

        var transparency_schema = SettingsSchemaSource.get_default ().lookup ("io.elementary.desktop.wingpanel", true);
        if (transparency_schema != null && transparency_schema.has_key ("use-transparency")) {
            transparency_settings = new Settings ("io.elementary.desktop.wingpanel");
            transparency_settings.changed["use-transparency"].connect (update_transparency);
            update_transparency ();
        }

        window_drag_manager = new WindowDragManager (this);

        var dismiss_click = new Gtk.GestureClick () {
            button = 0,
            propagation_phase = Gtk.PropagationPhase.CAPTURE
        };
        dismiss_click.pressed.connect ((n_press, x, y) => {
            var active_grid = WorkspaceGridPopover.active_popover;
            if (active_grid == null || !active_grid.visible) {
                return;
            }
            var picked = pick (x, y, Gtk.PickFlags.DEFAULT);
            if (picked != null) {
                var anchor = active_grid.get_parent ();
                if (picked == active_grid || picked.is_ancestor (active_grid) ||
                    (anchor != null && (picked == anchor || picked.is_ancestor (anchor)))) {
                    return;
                }
            }
            active_grid.close_grid_animated ();
        });
        ((Gtk.Widget) this).add_controller (dismiss_click);

        var dismiss_key = new Gtk.EventControllerKey () {
            propagation_phase = Gtk.PropagationPhase.CAPTURE
        };
        dismiss_key.modifiers.connect ((state) => {
            live_modifiers = state;
            return false;
        });
        dismiss_key.key_pressed.connect ((keyval, keycode, state) => {
            live_modifiers = state | modifier_mask_for_keyval (keyval);
            if (keyval == Gdk.Key.Escape) {
                var active_grid = WorkspaceGridPopover.active_popover;
                if (active_grid != null && active_grid.handle_escape_key ()) {
                    return true;
                }
            }
            if (keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter || keyval == Gdk.Key.ISO_Enter) {
                if ((state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK | Gdk.ModifierType.SUPER_MASK)) == 0) {
                    var active_grid = WorkspaceGridPopover.active_popover;
                    if (active_grid != null && active_grid.handle_activate_key ()) {
                        return true;
                    }
                }
            }
            return false;
        });
        dismiss_key.key_released.connect ((keyval, keycode, state) => {
            live_modifiers = state & ~modifier_mask_for_keyval (keyval);
        });
        ((Gtk.Widget) this).add_controller (dismiss_key);

        notify["is-active"].connect (() => {
            if (!is_active) {
                live_modifiers = 0;
                WorkspaceGridPopover.dismiss_on_focus_loss ();
            }
        });
    }

    private void update_transparency () {
        if (transparency_settings.get_boolean ("use-transparency")) {
            remove_css_class ("reduce-transparency");
        } else {
            add_css_class ("reduce-transparency");

        }
    }

    public void registry_handle_global (Wl.Registry wl_registry, uint32 name, string @interface, uint32 version) {
        if (@interface == "io_elementary_pantheon_shell_v1") {
            desktop_shell = wl_registry.bind<Pantheon.Desktop.Shell> (name, ref Pantheon.Desktop.Shell.iface, uint32.min (version, 1));
            unowned var surface = get_surface ();
            if (surface is Gdk.Wayland.Surface) {
                unowned var wl_surface = ((Gdk.Wayland.Surface) surface).get_wl_surface ();
                panel = desktop_shell.get_panel (wl_surface);
                panel.set_anchor (BOTTOM);
                panel.set_hide_mode (settings.get_enum ("autohide-mode"));
#if WORKSPACE_SWITCHER
                panel.request_visible_in_multitasking_view ();
#endif
            }
        }
    }

    private static Wl.RegistryListener registry_listener;
    private void init_panel () {
        unowned var surface = (Gdk.Toplevel) get_surface ();

        surface.compute_size.connect ((surface, size) => {
            // manually set shadow width since the additional margin we add to avoid icons clipping when
            // bouncing isn't added by default and instead counts to the frame
            var item_manager_width = ItemManager.get_default ().get_width ();
            var shadow_size = (surface.width - item_manager_width) / 2;
            var top_margin = TOP_MARGIN + shadow_size - 1;
            size.set_shadow_width (shadow_size, shadow_size, top_margin, shadow_size);
        });

        surface.layout.connect ((surface, width, height) => {
            // manually set input region since container's shadow are is the content of the window
            // and it still gets window events
            var item_manager_width = ItemManager.get_default ().get_width ();
            var shadow_size = (width - item_manager_width) / 2;
            var top_margin = TOP_MARGIN + shadow_size;
            surface.set_input_region (new Cairo.Region.rectangle ({
                shadow_size,
                top_margin,
                item_manager_width,
                height - top_margin
            }));

            if (initialized_blur) {
                return;
            }

            var new_snapshot = new Gtk.Snapshot ();
            snapshot (new_snapshot);

            var widget_border_radius = RenderNodeWalker.get_first_border_radius (new_snapshot.free_to_node (), null);

            if (widget_border_radius != null) {
                border_radius = widget_border_radius;
            }

            initialized_blur = true;

            if (panel != null) {
                panel.add_blur (0, 0, 0, BottomMargin.get_size (), border_radius);
            } else {
                update_panel_x11 ();
            }
        });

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
        } else {
            update_panel_x11 ();
        }
    }

    private void update_panel_x11 () {
        var display = Gdk.Display.get_default ();
        if (display is Gdk.X11.Display) {
            unowned var xdisplay = ((Gdk.X11.Display) display).get_xdisplay ();

            var window = ((Gdk.X11.Surface) get_surface ()).get_xid ();

            var prop = xdisplay.intern_atom ("_MUTTER_HINTS", false);

            var value = "anchor=8:hide-mode=%d:restore-previous-region=1:visible-in-multitasking-view=1".printf (settings.get_enum ("autohide-mode"));

            if (initialized_blur) {
                value += ":blur=0,0,0,%d,%d".printf (BottomMargin.get_size (), border_radius);
            }

            xdisplay.change_property (window, prop, X.XA_STRING, 8, 0, (uchar[]) value, value.length);
        }
    }
}
