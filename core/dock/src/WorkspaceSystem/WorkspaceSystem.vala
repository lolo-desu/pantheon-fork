/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2024 elementary, Inc. (https://elementary.io)
 */

public class Dock.WorkspaceSystem : Object {
    private static GLib.Once<WorkspaceSystem> instance;
    public static unowned WorkspaceSystem get_default () {
        return instance.once (() => { return new WorkspaceSystem (); });
    }

    public ListStore workspaces { get; private owned set; }
    private bool deleting_workspace = false;
    private uint64 sync_generation = 0;

    private WorkspaceSystem () { }

    construct {
        workspaces = new ListStore (typeof (Workspace));
    }

    public async void load () {
        yield sync_windows ();

        WindowSystem.get_default ().notify["windows"].connect (sync_windows);
        WindowSystem.get_default ().notify["active-workspace"].connect (sync_active_workspace);
        WindowSystem.get_default ().workspace_removed.connect (remove_workspace);
    }

    private Workspace add_workspace () {
        var workspace = new Workspace ();
        workspaces.append (workspace);
        return workspace;
    }

    private async void sync_windows () {
        uint64 my_generation = ++sync_generation;

        // We subtract 1 because we have separate button for dynamic workspace
        int raw_n = yield get_n_workspaces ();
        if (my_generation != sync_generation) {
            return;
        }
        int n_workspaces = (raw_n > 1) ? (raw_n - 1) : 0;

        var workspace_window_list = new GLib.GenericArray<GLib.GenericArray<Window>> ();
        for (var i = 0; i < n_workspaces; i++) {
            workspace_window_list.add (new GLib.GenericArray<Window> ());
        }

        foreach (var window in WindowSystem.get_default ().windows) {
            var workspace_index = window.workspace_index;

            if (workspace_index < 0 || workspace_index >= n_workspaces) {
                warning ("WorkspaceSystem.sync_windows: Unexpected window workspace index: %d", workspace_index);
                continue;
            }

            workspace_window_list[workspace_index].add (window);
        }

        // update windows in existing workspaces
        for (var i = 0; i < n_workspaces; i++) {
            Workspace workspace;
            if (i < workspaces.get_n_items ()) {
                workspace = (Workspace) workspaces.get_item (i);
            } else {
                workspace = add_workspace ();
            }

            workspace_window_list[i].sort (compare_func);

            workspace.update_windows (workspace_window_list[i]);
            workspace.index = i;
            workspace.update_active_workspace ();
        }

        // Trim any stale trailing workspaces if removal signals raced with sync
        while ((int) workspaces.get_n_items () > n_workspaces) {
            workspaces.remove (workspaces.get_n_items () - 1);
        }
    }

    private static int compare_func (Window a, Window b) {
        return (int) (a.time_appeared_on_workspace - b.time_appeared_on_workspace);
    }

    private async void sync_active_workspace () {
        for (uint i = 0; i < workspaces.get_n_items (); i++) {
            var workspace = (Workspace) workspaces.get_item (i);
            workspace.update_active_workspace ();
        }
    }

    private async void remove_workspace (int index) {
        int n_gala = yield get_n_workspaces ();
        int expected_items = (n_gala > 1) ? (n_gala - 1) : 0;

        if (index == n_gala) {
            index--;
        }

        if ((int) workspaces.get_n_items () <= expected_items) {
            return;
        }

        if (index < 0 || index >= (int) workspaces.get_n_items ()) {
            return;
        }

        workspaces.remove ((uint) index);

        for (uint i = 0; i < workspaces.get_n_items (); i++) {
            var ws = (Workspace) workspaces.get_item (i);
            ws.index = (int) i;
            ws.update_active_workspace ();
        }
    }

    public async void delete_workspace (int ws_index) {
        if (deleting_workspace) {
            return;
        }

        var di = WindowSystem.get_default ().desktop_integration;
        if (di == null) {
            warning ("WorkspaceSystem.delete_workspace: DesktopIntegration is null");
            return;
        }

        deleting_workspace = true;
        try {
            int n_workspaces = yield di.get_n_workspaces ();
            int target_ws_index = (ws_index < 0) ? (n_workspaces - 1) : ws_index;
            if (n_workspaces <= 1 || target_ws_index < 0 || target_ws_index >= n_workspaces) {
                return;
            }

            int active_ws = yield di.get_active_workspace ();
            var di_windows = yield di.get_windows ();

            var windows_to_move = new GLib.GenericArray<uint64?> ();
            int ws1_window_count = 0;

            foreach (unowned var w in di_windows) {
                unowned Variant? on_all_var = w.properties["on-all-workspaces"];
                if (on_all_var != null && on_all_var.is_of_type (VariantType.BOOLEAN) && on_all_var.get_boolean ()) {
                    continue;
                }

                unowned Variant? ws_var = w.properties["workspace-index"];
                if (ws_var == null || !ws_var.is_of_type (VariantType.INT32)) {
                    continue;
                }

                int w_ws = ws_var.get_int32 ();
                if (w_ws == target_ws_index) {
                    windows_to_move.add (w.uid);
                }
                if (w_ws == 1) {
                    ws1_window_count++;
                }
            }

            int target_index = (target_ws_index > 0) ? (target_ws_index - 1) : 1;

            // Trailing empty "New Workspace": if currently active, return to previous workspace; else no-op
            if (target_ws_index == n_workspaces - 1 && windows_to_move.length == 0) {
                if (active_ws == target_ws_index && target_index >= 0 && target_index < n_workspaces) {
                    yield di.activate_workspace (target_index);
                }
                return;
            }

            // Sole populated workspace (ws 0) paired only with the trailing empty workspace (ws 1): no-op
            if (target_ws_index == 0 && n_workspaces == 2 && ws1_window_count == 0) {
                return;
            }

            // Move every non-sticky window (including hidden/minimized) on target_ws_index to target_index
            for (uint i = 0; i < windows_to_move.length; i++) {
                uint64 uid = windows_to_move[i];
                try {
                    yield di.move_window_to_workspace (uid, target_index);
                } catch (Error e) {
                    debug ("WorkspaceSystem.delete_workspace: failed to move window %" + uint64.FORMAT + ": %s", uid, e.message);
                }

                // If target_ws_index == 0 and inactive, Gala may auto-prune ws 0 early when a parent window
                // carries its attached dialogs to target_index; stop immediately so already-moved
                // windows are not pushed into the shifted trailing empty workspace.
                if (target_ws_index == 0 && active_ws != 0 && i + 1 < windows_to_move.length) {
                    int current_n = yield di.get_n_workspaces ();
                    if (current_n < n_workspaces) {
                        break;
                    }
                }
            }

            // If deleting the active workspace (or an active empty middle workspace), activate target_index
            // so focus follows the moved windows and Mutter/Gala dynamic workspaces prunes target_ws_index.
            if (active_ws == target_ws_index) {
                int current_n = yield di.get_n_workspaces ();
                int activate_idx = target_index;
                if (activate_idx >= current_n) {
                    activate_idx = current_n - 1;
                }
                if (activate_idx >= 0 && activate_idx < current_n) {
                    int current_active = yield di.get_active_workspace ();
                    if (current_active != activate_idx) {
                        yield di.activate_workspace (activate_idx);
                    }
                }
            }
        } catch (Error e) {
            warning ("WorkspaceSystem.delete_workspace: %s", e.message);
        } finally {
            deleting_workspace = false;
        }
    }

    private async int get_n_workspaces () {
        if (WindowSystem.get_default ().desktop_integration == null) {
            critical ("DesktopIntegration is null");
            return 0;
        }

        try {
            return yield WindowSystem.get_default ().desktop_integration.get_n_workspaces ();
        } catch (Error e) {
            critical (e.message);
            return 0;
        }
    }

    public void reorder_workspace (Workspace workspace, int new_index) {
        uint pos;
        if (!workspaces.find (workspace, out pos)) {
            warning ("Tried to reorder a workspace that is not in the store");
            return;
        }

        workspaces.remove (pos);
        workspaces.insert (new_index, workspace);

        WindowSystem.get_default ().desktop_integration.reorder_workspace.begin (workspace.index, new_index);
    }

    public async void move_launcher_to_workspace (Launcher launcher, int target_ws_index) {
        unowned var ws_sys = WindowSystem.get_default ();
        var di = ws_sys.desktop_integration;
        if (di == null) {
            return;
        }

        yield ws_sys.end_dock_icon_drag ();

        int n_ws = 0;
        try {
            n_ws = yield di.get_n_workspaces ();
        } catch (Error e) {
            warning ("WorkspaceSystem.move_launcher_to_workspace: %s", e.message);
            return;
        }

        int ws_idx = (target_ws_index < 0) ? int.max (0, n_ws - 1) : target_ws_index;
        if (ws_idx < 0 || ws_idx >= n_ws) {
            return;
        }

        unowned var app = launcher.app;
        if (app.windows.length > 0) {
            int active_ws = ws_sys.active_workspace;
            var uids_to_move = new GLib.GenericArray<uint64?> ();

            for (uint i = 0; i < app.windows.length; i++) {
                var win = app.windows[i];
                if (win.workspace_index == active_ws) {
                    uids_to_move.add (win.uid);
                }
            }

            if (uids_to_move.length == 0) {
                uids_to_move.add (app.windows[0].uid);
            }

            for (uint i = 0; i < uids_to_move.length; i++) {
                uint64 uid = uids_to_move[i];
                var win = ws_sys.find_window (uid);
                if (win != null && win.workspace_index == ws_idx) {
                    continue;
                }
                try {
                    yield di.move_window_to_workspace (uid, ws_idx);
                } catch (Error e) {
                    debug ("WorkspaceSystem.move_launcher_to_workspace: failed to move %" + uint64.FORMAT + ": %s", uid, e.message);
                }
            }
        } else {
            try {
                yield di.activate_workspace (ws_idx);
            } catch (Error e) {
                warning ("WorkspaceSystem.move_launcher_to_workspace: failed to activate workspace %d: %s", ws_idx, e.message);
            }

            var display = Gdk.Display.get_default ();
            if (display != null) {
                var context = display.get_app_launch_context ();
                context.set_timestamp (Gdk.CURRENT_TIME);
                app.launch (context);
            }
        }
    }

    public async void move_window_to_dynamic_workspace (uint64 uid) {
        uint64[] single = { uid };
        yield move_windows_to_workspace (single, -1);
    }

    public async void move_windows_to_workspace (uint64[] uids, int target_ws_index) {
        if (uids.length == 0) {
            return;
        }

        unowned var ws_sys = WindowSystem.get_default ();
        var di = ws_sys.desktop_integration;
        if (di == null) {
            return;
        }

        int n_ws = 0;
        try {
            n_ws = yield di.get_n_workspaces ();
        } catch (Error e) {
            warning ("WorkspaceSystem.move_windows_to_workspace: %s", e.message);
            return;
        }

        // Resolve target workspace ONCE upfront: for '+' (target_ws_index < 0), lock the
        // single trailing empty workspace index (n_ws - 1) so every window in the batch
        // lands together in the same new workspace instead of spawning N separate workspaces.
        int target_ws = (target_ws_index < 0) ? int.max (0, n_ws - 1) : target_ws_index;
        if (target_ws < 0 || target_ws >= n_ws) {
            return;
        }

        var unique_uids = new GLib.GenericArray<uint64?> ();
        foreach (uint64 uid in uids) {
            if (uid == 0) {
                continue;
            }
            bool dup = false;
            for (uint j = 0; j < unique_uids.length; j++) {
                uint64 existing = unique_uids[j];
                if (existing == uid) {
                    dup = true;
                    break;
                }
            }
            if (dup) {
                continue;
            }
            var win = ws_sys.find_window (uid);
            if (win != null && win.workspace_index == target_ws) {
                continue;
            }
            unique_uids.add (uid);
        }

        if (unique_uids.length == 0) {
            return;
        }

        uint64 anchor_uid = 0;
        int current_target = target_ws;

        for (uint i = 0; i < unique_uids.length; i++) {
            uint64 uid = unique_uids[i];

            // For subsequent windows in a batch, follow the first moved window's live
            // workspace index so dynamic workspace pruning (e.g. an inactive source workspace
            // auto-pruning when a parent carries its dialogs) can never split the batch.
            if (anchor_uid != 0) {
                try {
                    var di_windows = yield di.get_windows ();
                    int anchor_ws = -1;
                    int uid_ws = -1;
                    bool uid_found = false;

                    foreach (unowned var w in di_windows) {
                        unowned Variant? ws_var = w.properties["workspace-index"];
                        int w_ws = (ws_var != null && ws_var.is_of_type (VariantType.INT32)) ? ws_var.get_int32 () : -1;
                        if (w.uid == anchor_uid) {
                            unowned Variant? on_all = w.properties["on-all-workspaces"];
                            bool sticky = (on_all != null && on_all.is_of_type (VariantType.BOOLEAN) && on_all.get_boolean ());
                            if (!sticky && w_ws >= 0) {
                                anchor_ws = w_ws;
                            }
                        }
                        if (w.uid == uid) {
                            uid_found = true;
                            uid_ws = w_ws;
                        }
                    }

                    if (!uid_found) {
                        continue;
                    }
                    if (anchor_ws >= 0) {
                        current_target = anchor_ws;
                    }
                    if (uid_ws == current_target) {
                        continue;
                    }
                } catch (Error e) {
                    debug ("WorkspaceSystem.move_windows_to_workspace: failed to query live windows: %s", e.message);
                }
            }

            try {
                yield di.move_window_to_workspace (uid, current_target);
                if (anchor_uid == 0) {
                    anchor_uid = uid;
                }
            } catch (Error e) {
                debug ("WorkspaceSystem.move_windows_to_workspace: failed to move %" + uint64.FORMAT + " to %d: %s", uid, current_target, e.message);
            }
        }
    }
}
