/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2025 elementary, Inc. (https://elementary.io)
 */

public class Dock.WorkspaceIconGroup : BaseIconGroup, WorkspaceItem {
    public Workspace workspace { get; construct; }

    public GLib.ListStore additional_icons { private get; construct; }

    public int workspace_index { get { return workspace.index; } }

    private Gtk.Revealer running_revealer;
    private Gtk.Image collapse_arrow;
    private WorkspaceGridPopover? grid_popover = null;
    private ulong dot_setting_id = 0;

    public WorkspaceIconGroup (Workspace workspace) {
        var additional_icons = new GLib.ListStore (typeof (GLib.Icon));

        var workspace_icons = new Gtk.MapListModel (workspace.windows, (window) => {
            return ((Window) window).icon;
        });

        var icon_sources_list_store = new GLib.ListStore (typeof (GLib.ListModel));
        icon_sources_list_store.append (additional_icons);
        icon_sources_list_store.append (workspace_icons);

        var flatten_model = new Gtk.FlattenListModel (icon_sources_list_store);

        Object (
            workspace: workspace,
            additional_icons: additional_icons,
            icons: flatten_model,
            group: Group.WORKSPACE
        );
    }

    construct {
        var running_indicator = new Gtk.Image.from_icon_name ("pager-checked-symbolic");
        running_indicator.add_css_class ("running-indicator");

        var running_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            halign = Gtk.Align.CENTER
        };
        running_box.append (running_indicator);

        running_revealer = new Gtk.Revealer () {
            can_target = false,
            child = running_box,
            overflow = Gtk.Overflow.VISIBLE,
            transition_type = Gtk.RevealerTransitionType.CROSSFADE,
            valign = Gtk.Align.END
        };
        insert_child_after (running_revealer, bin);

        collapse_arrow = new Gtk.Image.from_icon_name ("pan-down-symbolic") {
            pixel_size = compute_collapse_arrow_size (),
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
            can_target = false,
            focusable = false
        };
        collapse_arrow.add_css_class ("workspace-collapse-arrow");
        overlay.add_overlay (collapse_arrow);

        notify["icon-size"].connect (() => {
            if (collapse_arrow != null) {
                collapse_arrow.pixel_size = compute_collapse_arrow_size ();
            }
        });

        grid_popover = new WorkspaceGridPopover (workspace);
        grid_popover.set_parent (this);
        grid_popover.morph_state_changed.connect ((expanded) => {
            if (expanded) {
                add_css_class ("workspace-morphed");
            } else {
                remove_css_class ("workspace-morphed");
            }
        });
        grid_popover.closed.connect (() => {
            remove_css_class ("workspace-morphed");
        });
        popover_menu = grid_popover;

        workspace.bind_property ("is-active-workspace", this, "state", SYNC_CREATE, (binding, from_value, ref to_value) => {
            var new_val = from_value.get_boolean () ? State.ACTIVE : State.HIDDEN;
            to_value.set_enum (new_val);
            return true;
        });

        notify["state"].connect (update_active_dot);
        notify["moving"].connect (update_active_dot);
        dot_setting_id = DockSettings.get_default ().notify["dock-workspace-active-dot"].connect (update_active_dot);
        update_active_dot ();

        gesture_click.button = 0;
        gesture_click.pressed.connect (on_click_pressed);
        gesture_click.released.connect (on_click_released);

        var window_drop_target = new Gtk.DropTarget (GLib.Type.INVALID, Gdk.DragAction.MOVE) {
            preload = true
        };
        window_drop_target.set_gtypes ({ typeof (Dock.WindowDragBatch), typeof (Dock.Window) });
        window_drop_target.enter.connect ((x, y) => {
            var val = window_drop_target.get_value ();
            if (val != null) {
                var obj = val.get_object ();
                if (obj is Dock.WindowDragBatch) {
                    var batch = (Dock.WindowDragBatch) obj;
                    if (batch.source_workspace != workspace) {
                        add_css_class ("workspace-drop-target");
                    }
                    return Gdk.DragAction.MOVE;
                }
                if (obj is Dock.Window) {
                    if (((Dock.Window) obj).workspace_index != resolve_target_workspace_index ()) {
                        add_css_class ("workspace-drop-target");
                    }
                    return Gdk.DragAction.MOVE;
                }
                return 0;
            }
            add_css_class ("workspace-drop-target");
            return Gdk.DragAction.MOVE;
        });
        window_drop_target.motion.connect ((x, y) => {
            var val = window_drop_target.get_value ();
            if (val != null) {
                var obj = val.get_object ();
                if (obj is Dock.WindowDragBatch) {
                    var batch = (Dock.WindowDragBatch) obj;
                    if (batch.source_workspace != workspace) {
                        add_css_class ("workspace-drop-target");
                    } else {
                        remove_css_class ("workspace-drop-target");
                    }
                    return Gdk.DragAction.MOVE;
                }
                if (obj is Dock.Window) {
                    if (((Dock.Window) obj).workspace_index != resolve_target_workspace_index ()) {
                        add_css_class ("workspace-drop-target");
                    } else {
                        remove_css_class ("workspace-drop-target");
                    }
                    return Gdk.DragAction.MOVE;
                }
                return 0;
            }
            add_css_class ("workspace-drop-target");
            return Gdk.DragAction.MOVE;
        });
        window_drop_target.leave.connect (() => {
            remove_css_class ("workspace-drop-target");
        });
        window_drop_target.drop.connect ((val, x, y) => {
            remove_css_class ("workspace-drop-target");
            var obj = val.get_object ();
            if (obj is Dock.WindowDragBatch) {
                var batch = (Dock.WindowDragBatch) obj;
                int target_ws = resolve_target_workspace_index ();
                batch.drop_accepted = true;
                if (batch.source_workspace == workspace || batch.all_on_workspace (target_ws)) {
                    batch.was_noop = true;
                    return true;
                }
                batch.was_noop = false;
                WorkspaceSystem.get_default ().move_windows_to_workspace.begin (batch.uids, target_ws);
                return true;
            }
            if (obj is Dock.Window) {
                var win = (Dock.Window) obj;
                int target_ws = resolve_target_workspace_index ();
                if (win.workspace_index != target_ws) {
                    WindowSystem.get_default ().move_window_to_workspace.begin (win.uid, target_ws);
                }
                return true;
            }
            return false;
        });
        add_controller (window_drop_target);
    }

    ~WorkspaceIconGroup () {
        teardown_workspace_item ();
    }

    public override void cleanup () {
        teardown_workspace_item ();
        base.cleanup ();
    }

    private void teardown_workspace_item () {
        if (dot_setting_id != 0) {
            unowned var ds = DockSettings.get_default ();
            if (SignalHandler.is_connected (ds, dot_setting_id)) {
                SignalHandler.disconnect (ds, dot_setting_id);
            }
            dot_setting_id = 0;
        }
        if (grid_popover != null) {
            remove_css_class ("workspace-morphed");
            var gp = grid_popover;
            grid_popover = null;
            popover_menu = null;
            gp.cleanup ();
            if (gp.parent != null) {
                gp.unparent ();
            }
            gp.dispose ();
        }
    }

    private int compute_collapse_arrow_size () {
        return (int) Math.round (((double) icon_size * 0.42).clamp (14.0, 28.0));
    }

    private void update_active_dot () {
        if (running_revealer == null) {
            return;
        }
        bool show_dot = DockSettings.get_default ().dock_workspace_active_dot && (state == State.ACTIVE) && !moving;
        running_revealer.reveal_child = show_dot;
        running_revealer.sensitive = true;
    }

    private int resolve_target_workspace_index () {
        uint pos;
        if (WorkspaceSystem.get_default ().workspaces.find (workspace, out pos)) {
            return (int) pos;
        }
        return workspace.index;
    }

    protected override Gdk.DragAction on_foreign_drop_enter (Object obj, double x, double y) {
        var launcher = obj as Launcher;
        if (launcher != null && !launcher.edit_drag_mode) {
            add_css_class ("workspace-drop-target");
            return Gdk.DragAction.MOVE;
        }
        return 0;
    }

    protected override Gdk.DragAction on_foreign_drop_motion (Object obj, double x, double y) {
        var launcher = obj as Launcher;
        if (launcher != null && !launcher.edit_drag_mode) {
            add_css_class ("workspace-drop-target");
            return Gdk.DragAction.MOVE;
        }
        return 0;
    }

    protected override void on_foreign_drop_leave () {
        remove_css_class ("workspace-drop-target");
    }

    protected override bool on_foreign_drop (Object obj) {
        remove_css_class ("workspace-drop-target");
        var launcher = obj as Launcher;
        if (launcher != null && !launcher.edit_drag_mode) {
            int target_ws = resolve_target_workspace_index ();
            WorkspaceSystem.get_default ().move_launcher_to_workspace.begin (launcher, target_ws);
            return true;
        }
        return false;
    }

    private void on_click_pressed (int n_press, double x, double y) {
        uint btn = gesture_click.get_current_button ();
        if (btn == Gdk.BUTTON_MIDDLE && DockSettings.get_default ().dock_workspace_middle_click_delete) {
            gesture_click.set_state (Gtk.EventSequenceState.CLAIMED);
        } else if (btn == Gdk.BUTTON_SECONDARY) {
            gesture_click.set_state (Gtk.EventSequenceState.CLAIMED);
        }
    }

    private void on_click_released (int n_press, double x, double y) {
        if (moving || !contains (x, y)) {
            return;
        }

        uint pos;
        if (!WorkspaceSystem.get_default ().workspaces.find (workspace, out pos)) {
            return;
        }

        switch (gesture_click.get_current_button ()) {
            case Gdk.BUTTON_PRIMARY:
                gesture_click.set_state (Gtk.EventSequenceState.CLAIMED);
                if (grid_popover != null && grid_popover.visible) {
                    grid_popover.close_grid_animated ();
                    return;
                }
                workspace.activate ();
                break;
            case Gdk.BUTTON_MIDDLE:
                if (DockSettings.get_default ().dock_workspace_middle_click_delete) {
                    gesture_click.set_state (Gtk.EventSequenceState.CLAIMED);
                    if (grid_popover != null && grid_popover.visible) {
                        grid_popover.close_grid_immediate ();
                    }
                    WorkspaceSystem.get_default ().delete_workspace.begin ((int) pos);
                }
                break;
            case Gdk.BUTTON_SECONDARY:
                gesture_click.set_state (Gtk.EventSequenceState.CLAIMED);
                popover_tooltip.popdown ();
                if (grid_popover != null) {
                    grid_popover.toggle_grid ();
                }
                break;
        }
    }

    public void window_entered (Window window) {
        if (window.workspace_index == workspace.index) {
            return;
        }

        additional_icons.append (window.icon);
        set_state_flags (DROP_ACTIVE, false);
    }

    public void window_left () {
        additional_icons.remove_all ();
        unset_state_flags (DROP_ACTIVE);
    }
}
