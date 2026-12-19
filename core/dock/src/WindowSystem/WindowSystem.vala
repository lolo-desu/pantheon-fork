/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2025 elementary, Inc. (https://elementary.io)
 */

 public class Dock.WindowSystem : Object {
    private static GLib.Once<WindowSystem> instance;
    public static unowned WindowSystem get_default () {
        return instance.once (() => { return new WindowSystem (); });
    }

    public signal void workspace_removed (int index);
    public signal void dock_icon_drag_pulled (string app_id, uint64 uid, int cursor_x, int cursor_y);
    public signal void dock_icon_drag_released (string app_id, uint64 uid, int drop_x, int drop_y);
    public signal void dock_dismiss_popovers ();

    public DesktopIntegration? desktop_integration { get; private set; }
    public GLib.GenericArray<Window> windows { get; private owned set; }
    public int active_workspace { get; private set; default = 0; }
    public uint64 last_focused_uid { get; private set; default = 0; }
    public int64 last_focused_time_us { get; private set; default = 0; }

    public void clear_last_focused_if (uint64 uid) {
        if (last_focused_uid == uid) {
            last_focused_uid = 0;
            last_focused_time_us = 0;
        }
    }

    public bool has_any_focused_window () {
        for (uint i = 0; i < windows.length; i++) {
            var w = windows[i];
            if (w.has_focus && !w.is_hidden) {
                return true;
            }
        }
        return false;
    }

    private WindowSystem () {}

    construct {
        windows = new GLib.GenericArray<Window> ();
        load.begin ();
    }

    private async void load () {
        try {
            desktop_integration = yield GLib.Bus.get_proxy<Dock.DesktopIntegration> (
                SESSION,
                "org.pantheon.gala",
                "/org/pantheon/gala/DesktopInterface"
            );

            yield sync_windows ();
            yield sync_active_workspace ();

            desktop_integration.windows_changed.connect (sync_windows);
            desktop_integration.active_workspace_changed.connect (sync_active_workspace);
            desktop_integration.workspace_removed.connect ((index) => workspace_removed (index));
            desktop_integration.dock_icon_drag_pulled.connect ((app_id, uid, cursor_x, cursor_y) => {
                dock_icon_drag_pulled (app_id, uid, cursor_x, cursor_y);
            });
            desktop_integration.dock_icon_drag_released.connect ((app_id, uid, drop_x, drop_y) => {
                dock_icon_drag_released (app_id, uid, drop_x, drop_y);
            });
            desktop_integration.dock_dismiss_popovers.connect (() => {
                dock_dismiss_popovers ();
            });
        } catch (Error e) {
            critical ("Failed to get desktop integration: %s", e.message);
        }
    }

    public Window? find_window (uint64 uid) {
        foreach (var window in windows) {
            if (window.uid == uid) {
                return window;
            }
        }

        return null;
    }

    private async void sync_windows () requires (desktop_integration != null) {
        DesktopIntegration.Window[] di_windows;
        try {
            di_windows = yield desktop_integration.get_windows ();
        } catch (Error e) {
            critical (e.message);
            return;
        }

        var new_windows = new GLib.GenericArray<Window> ();
        uint64 focused_uid = 0;
        bool last_still_visible = false;
        foreach (unowned var di_window in di_windows) {
            var window = find_window (di_window.uid);
            if (window == null) {
                window = new Window (di_window.uid);
            }

            window.update_properties (di_window.properties);

            if (window.has_focus && !window.is_hidden) {
                focused_uid = window.uid;
            }
            if (window.uid == last_focused_uid && !window.is_hidden) {
                last_still_visible = true;
            }

            new_windows.add (window);
        }

        if (focused_uid != 0) {
            last_focused_uid = focused_uid;
            last_focused_time_us = GLib.get_monotonic_time ();
        } else if (!last_still_visible) {
            last_focused_uid = 0;
            last_focused_time_us = 0;
        }

        windows = new_windows;
    }

    private async void sync_active_workspace () requires (desktop_integration != null) {
        try {
            active_workspace = yield desktop_integration.get_active_workspace ();
        } catch (Error e) {
            critical (e.message);
        }
    }

    public async void move_window_to_workspace (uint64 window, int workspace) requires (desktop_integration != null) {
        try {
            yield desktop_integration.move_window_to_workspace (window, workspace);
        } catch (Error e) {
            critical ("Failed to move window to workspace: %s", e.message);
        }
    }

    public async void focus_window (uint64 uid) {
        if (desktop_integration == null) {
            return;
        }
        try {
            yield desktop_integration.focus_window (uid);
        } catch (Error e) {
            debug ("Failed to focus window %" + uint64.FORMAT + ": %s", uid, e.message);
        }
    }

    public async void minimize_window (uint64 uid, int target_x, int target_y, int icon_size, bool has_target) {
        if (desktop_integration == null) {
            return;
        }
        try {
            yield desktop_integration.minimize_window (uid, target_x, target_y, icon_size, has_target);
        } catch (DBusError.UNKNOWN_METHOD e) {
            debug ("DesktopIntegration.MinimizeWindow not available on running Gala: %s", e.message);
        } catch (Error e) {
            debug ("Failed to minimize window %" + uint64.FORMAT + ": %s", uid, e.message);
        }
    }

    public async void close_window (uint64 uid) {
        if (desktop_integration == null) {
            return;
        }
        try {
            yield desktop_integration.close_window (uid);
        } catch (DBusError.UNKNOWN_METHOD e) {
            debug ("DesktopIntegration.CloseWindow not available on running Gala: %s", e.message);
        } catch (Error e) {
            debug ("Failed to close window %" + uint64.FORMAT + ": %s", uid, e.message);
        }
    }

    public async void begin_dock_icon_drag (string app_id, uint64 preferred_uid) {
        if (desktop_integration == null) {
            return;
        }
        try {
            yield desktop_integration.begin_dock_icon_drag (app_id, preferred_uid);
        } catch (DBusError.UNKNOWN_METHOD e) {
            debug ("DesktopIntegration.BeginDockIconDrag not available on running Gala: %s", e.message);
        } catch (Error e) {
            debug ("Failed to begin dock icon drag: %s", e.message);
        }
    }

    public async void end_dock_icon_drag () {
        if (desktop_integration == null) {
            return;
        }
        try {
            yield desktop_integration.end_dock_icon_drag ();
        } catch (DBusError.UNKNOWN_METHOD e) {
            debug ("DesktopIntegration.EndDockIconDrag not available on running Gala: %s", e.message);
        } catch (Error e) {
            debug ("Failed to end dock icon drag: %s", e.message);
        }
    }

    public async void emerge_window_from_point (uint64 uid, int x, int y) {
        if (desktop_integration == null) {
            return;
        }
        try {
            yield desktop_integration.emerge_window_from_point (uid, x, y);
        } catch (DBusError.UNKNOWN_METHOD e) {
            debug ("DesktopIntegration.EmergeWindowFromPoint not available on running Gala; falling back to FocusWindow");
            yield focus_window (uid);
        } catch (Error e) {
            debug ("Failed to emerge window %" + uint64.FORMAT + ": %s", uid, e.message);
            yield focus_window (uid);
        }
    }

    public async void set_dock_popover_blur (
        bool active,
        uint left,
        uint right,
        uint top,
        uint bottom,
        uint clip_radius
    ) {
        if (desktop_integration == null) {
            return;
        }
        try {
            yield desktop_integration.set_dock_popover_blur (active, left, right, top, bottom, clip_radius);
        } catch (DBusError.UNKNOWN_METHOD e) {
            debug ("DesktopIntegration.SetDockPopoverBlur not available on running Gala: %s", e.message);
        } catch (Error e) {
            debug ("Failed to set dock popover blur: %s", e.message);
        }
    }

    public async void set_dock_popover_blur_opacity (double opacity) {
        if (desktop_integration == null) {
            return;
        }
        try {
            yield desktop_integration.set_dock_popover_blur_opacity (opacity);
        } catch (DBusError.UNKNOWN_METHOD e) {
            debug ("DesktopIntegration.SetDockPopoverBlurOpacity not available on running Gala: %s", e.message);
        } catch (Error e) {
            debug ("Failed to set dock popover blur opacity: %s", e.message);
        }
    }
}
