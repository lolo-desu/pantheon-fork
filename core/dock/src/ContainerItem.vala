/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2025 elementary, Inc. (https://elementary.io)
 */

public abstract class Dock.ContainerItem : BaseItem {
    class construct {
        set_css_name ("icongroup");
    }

    public Gtk.Widget child { get { return container.child; } set { container.child = value; } }

    private Granite.Bin container;
    private ulong ws_dot_notify_id = 0;

    construct {
        container = new Granite.Bin ();
        container.add_css_class ("icon-group-bin");
        bind_property ("icon-size", container, "width-request", SYNC_CREATE);
        bind_property ("icon-size", container, "height-request", SYNC_CREATE);

        overlay.child = container;

        notify["state"].connect (update_running_class);
        notify["moving"].connect (update_running_class);

        if (this is WorkspaceItem) {
            ws_dot_notify_id = DockSettings.get_default ().notify["dock-workspace-active-dot"].connect (update_running_class);
        }

        update_running_class ();
    }

    ~ContainerItem () {
        disconnect_container_signals ();
    }

    public override void cleanup () {
        disconnect_container_signals ();
        base.cleanup ();
    }

    private void disconnect_container_signals () {
        if (ws_dot_notify_id != 0) {
            unowned var ds = DockSettings.get_default ();
            if (SignalHandler.is_connected (ds, ws_dot_notify_id)) {
                SignalHandler.disconnect (ds, ws_dot_notify_id);
            }
            ws_dot_notify_id = 0;
        }
    }

    private void update_running_class () {
        bool suppress_running_shadow = (this is WorkspaceItem) && DockSettings.get_default ().dock_workspace_active_dot;
        if (!suppress_running_shadow && (state != HIDDEN) && !moving) {
            add_css_class ("running");
        } else if (has_css_class ("running")) {
            remove_css_class ("running");
        }
    }
}
