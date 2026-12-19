/*
 * Copyright 2022 elementary, Inc. <https://elementary.io>
 * Copyright 2022 Corentin Noël <tintou@noel.tf>
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

[DBus (name="org.pantheon.gala.DesktopIntegration")]
public interface Dock.DesktopIntegration : GLib.Object {
    public struct RunningApplication {
        string app_id;
        GLib.HashTable<string, Variant> details;
    }

    public struct Window {
        uint64 uid;
        GLib.HashTable<string, Variant> properties;
    }

    public abstract uint version { get; default = 1; }

    public signal void running_applications_changed ();
    public signal void windows_changed ();
    public signal void active_workspace_changed ();
    public signal void workspace_removed (int index);
    public signal void dock_icon_drag_pulled (string app_id, uint64 uid, int cursor_x, int cursor_y);
    public signal void dock_icon_drag_released (string app_id, uint64 uid, int drop_x, int drop_y);
    public signal void dock_dismiss_popovers ();

    public abstract async RunningApplication[] get_running_applications () throws GLib.DBusError, GLib.IOError;
    public abstract async Window[] get_windows () throws GLib.DBusError, GLib.IOError;
    public abstract async void show_windows_for (string app_id) throws GLib.DBusError, GLib.IOError;
    public abstract async void focus_window (uint64 uid) throws GLib.DBusError, GLib.IOError;
    public abstract async void minimize_window (uint64 uid, int target_x, int target_y, int icon_size, bool has_target) throws GLib.DBusError, GLib.IOError;
    public abstract async void close_window (uint64 uid) throws GLib.DBusError, GLib.IOError;
    public abstract async void move_window_to_workspace (uint64 window, int workspace) throws GLib.DBusError, GLib.IOError;
    public abstract async void activate_workspace (int index) throws GLib.DBusError, GLib.IOError;
    public abstract async int get_n_workspaces () throws GLib.DBusError, GLib.IOError;
    public abstract async int get_active_workspace () throws GLib.DBusError, GLib.IOError;
    public abstract async void reorder_workspace (int index, int new_index) throws GLib.DBusError, GLib.IOError;
    public abstract async void begin_dock_icon_drag (string app_id, uint64 preferred_uid) throws GLib.DBusError, GLib.IOError;
    public abstract async void end_dock_icon_drag () throws GLib.DBusError, GLib.IOError;
    public abstract async void emerge_window_from_point (uint64 uid, int x, int y) throws GLib.DBusError, GLib.IOError;
    public abstract async void set_dock_popover_blur (bool active, uint left, uint right, uint top, uint bottom, uint clip_radius) throws GLib.DBusError, GLib.IOError;
    public abstract async void set_dock_popover_blur_opacity (double opacity) throws GLib.DBusError, GLib.IOError;
}
