/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2025 elementary, Inc. (https://elementary.io)
 */

public class Dock.DynamicWorkspaceIcon : ContainerItem, WorkspaceItem {
    public int workspace_index { get { return (int) WorkspaceSystem.get_default ().workspaces.get_n_items (); } }

    private Gtk.Image image;
    private Gtk.Revealer running_revealer;
    private ulong dot_setting_id = 0;

    public DynamicWorkspaceIcon () {
        Object (group: Group.NONE);
    }

    construct {
        var keybinding_settings = new GLib.Settings ("io.elementary.desktop.wm.keybindings");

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

        image = new Gtk.Image.from_icon_name ("list-add-symbolic") {
            hexpand = true,
            vexpand = true
        };
        image.add_css_class ("add-image");

        child = image;
        tooltip_text = Granite.markup_accel_tooltip (
            keybinding_settings.get_strv ("switch-to-workspace-last"),
            _("New Workspace")
        );

        WorkspaceSystem.get_default ().workspaces.items_changed.connect (update_active_state);
        WindowSystem.get_default ().notify["active-workspace"].connect (update_active_state);

        notify["state"].connect (update_active_dot);
        notify["moving"].connect (update_active_dot);
        dot_setting_id = DockSettings.get_default ().notify["dock-workspace-active-dot"].connect (update_active_dot);

        update_active_state ();
        update_active_dot ();

        dock_settings.bind_with_mapping (
            "icon-size", image, "pixel_size", DEFAULT | GET,
            (value, variant, user_data) => {
                var icon_size = variant.get_int32 ();
                value.set_int (icon_size / 2);
                return true;
            },
            (value, expected_type, user_data) => {
                return new Variant.maybe (null, null);
            },
            null, null
        );

        gesture_click.button = 0;
        gesture_click.pressed.connect (on_click_pressed);
        gesture_click.released.connect (on_click_released);

        var dynamic_drop_target = new Gtk.DropTarget (GLib.Type.INVALID, Gdk.DragAction.MOVE) {
            preload = true
        };
        dynamic_drop_target.set_gtypes ({ typeof (BaseItem), typeof (Dock.WindowDragBatch), typeof (Dock.Window) });
        dynamic_drop_target.enter.connect ((x, y) => {
            var val = dynamic_drop_target.get_value ();
            if (val != null) {
                var obj = val.get_object ();
                if (obj is Dock.WindowDragBatch || obj is Dock.Window || (obj is Launcher && !((Launcher) obj).edit_drag_mode)) {
                    add_css_class ("workspace-drop-target");
                    return Gdk.DragAction.MOVE;
                }
                return 0;
            }
            return Gdk.DragAction.MOVE;
        });
        dynamic_drop_target.motion.connect ((x, y) => {
            var val = dynamic_drop_target.get_value ();
            if (val != null) {
                var obj = val.get_object ();
                if (obj is Dock.WindowDragBatch || obj is Dock.Window || (obj is Launcher && !((Launcher) obj).edit_drag_mode)) {
                    add_css_class ("workspace-drop-target");
                    return Gdk.DragAction.MOVE;
                }
                return 0;
            }
            return Gdk.DragAction.MOVE;
        });
        dynamic_drop_target.leave.connect (() => {
            remove_css_class ("workspace-drop-target");
        });
        dynamic_drop_target.drop.connect ((val, x, y) => {
            remove_css_class ("workspace-drop-target");
            var obj = val.get_object ();
            if (obj is Launcher) {
                var launcher = (Launcher) obj;
                if (launcher.edit_drag_mode) {
                    return false;
                }
                launcher.moving = false;
                WorkspaceSystem.get_default ().move_launcher_to_workspace.begin (launcher, -1);
                return true;
            }
            if (obj is Dock.WindowDragBatch) {
                var batch = (Dock.WindowDragBatch) obj;
                batch.drop_accepted = true;
                batch.was_noop = false;
                WorkspaceSystem.get_default ().move_windows_to_workspace.begin (batch.uids, -1);
                return true;
            }
            if (obj is Dock.Window) {
                var win = (Dock.Window) obj;
                WorkspaceSystem.get_default ().move_window_to_dynamic_workspace.begin (win.uid);
                return true;
            }
            return false;
        });
        add_controller (dynamic_drop_target);
    }

    ~DynamicWorkspaceIcon () {
        if (dot_setting_id != 0) {
            unowned var ds = DockSettings.get_default ();
            if (SignalHandler.is_connected (ds, dot_setting_id)) {
                SignalHandler.disconnect (ds, dot_setting_id);
            }
            dot_setting_id = 0;
        }
    }

    private void update_active_dot () {
        if (running_revealer == null) {
            return;
        }
        bool show_dot = DockSettings.get_default ().dock_workspace_active_dot && (state == State.ACTIVE) && !moving;
        running_revealer.reveal_child = show_dot;
        running_revealer.sensitive = true;
    }

    private void on_click_pressed (int n_press, double x, double y) {
        if (gesture_click.get_current_button () == Gdk.BUTTON_MIDDLE &&
            DockSettings.get_default ().dock_workspace_middle_click_delete) {
            gesture_click.set_state (Gtk.EventSequenceState.CLAIMED);
        }
    }

    private void on_click_released (int n_press, double x, double y) {
        if (!contains (x, y)) {
            return;
        }

        switch (gesture_click.get_current_button ()) {
            case Gdk.BUTTON_PRIMARY:
                gesture_click.set_state (Gtk.EventSequenceState.CLAIMED);
                switch_to_new_workspace.begin ();
                break;
            case Gdk.BUTTON_MIDDLE:
                if (DockSettings.get_default ().dock_workspace_middle_click_delete) {
                    gesture_click.set_state (Gtk.EventSequenceState.CLAIMED);
                    int last_populated = (int) WorkspaceSystem.get_default ().workspaces.get_n_items () - 1;
                    if (last_populated >= 0) {
                        WorkspaceSystem.get_default ().delete_workspace.begin (-1);
                    }
                }
                break;
        }
    }

    private void update_active_state () {
        unowned var workspace_system = WorkspaceSystem.get_default ();
        unowned var window_system = WindowSystem.get_default ();
        state = (workspace_system.workspaces.get_n_items () == window_system.active_workspace) ? State.ACTIVE : State.HIDDEN;
    }

    private async void switch_to_new_workspace () {
        var n_workspaces = (int) WorkspaceSystem.get_default ().workspaces.get_n_items ();
        var index = WindowSystem.get_default ().active_workspace;

        if (index == n_workspaces) {
            GalaDBus.open_multitasking_view ();
            return;
        }

        try {
            yield WindowSystem.get_default ().desktop_integration.activate_workspace (n_workspaces);
        } catch (Error e) {
            warning ("Couldn't switch to new workspace: %s", e.message);
        }
    }

    public void window_entered (Window window) {
        image.gicon = window.icon;
        set_state_flags (DROP_ACTIVE, false);
    }

    public void window_left () {
        image.icon_name = "list-add-symbolic";
        unset_state_flags (DROP_ACTIVE);
    }
}
