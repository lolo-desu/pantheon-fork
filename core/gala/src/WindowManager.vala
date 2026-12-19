//
//  Copyright (C) 2012-2014 Tom Beckmann, Rico Tzschichholz
//                2025-2026 elementary, Inc.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

namespace Gala {
    public class WindowManagerGala : Meta.Plugin, WindowManager {
        private class SizeChangeInfo {
            public Meta.SizeChange change;
            public Mtk.Rectangle old_rect;
            public Clutter.Actor snapshot;

            public SizeChangeInfo (Meta.SizeChange change, Mtk.Rectangle old_rect, Clutter.Actor snapshot) {
                this.change = change;
                this.old_rect = old_rect;
                this.snapshot = snapshot;
            }
        }

        private const string OPEN_MULTITASKING_VIEW = "dbus-send --session --dest=org.pantheon.gala --print-reply /org/pantheon/gala org.pantheon.gala.PerformAction int32:1";
        private const string OPEN_APPLICATIONS_MENU = "io.elementary.wingpanel --toggle-indicator=app-launcher";

        /**
         * {@inheritDoc}
         */
        public Clutter.Actor ui_group { get; protected set; }

        /**
         * {@inheritDoc}
         */
        public Clutter.Stage stage { get; protected set; }

        /**
         * {@inheritDoc}
         */
        public Clutter.Actor window_group { get; protected set; }

        /**
         * {@inheritDoc}
         */
        public Clutter.Actor top_window_group { get; protected set; }

        /**
         * {@inheritDoc}
         */
        public Meta.BackgroundGroup background_group { get; protected set; }

        private LayoutManager layout_manager;

        internal MultitaskingView? multitasking_view {
            get { return layout_manager != null ? layout_manager.multitasking_view : null; }
        }

        public ScreenSaverManager? screensaver { get; private set; }

        private HotCornerManager? hot_corner_manager = null;

        private KeyboardManager keyboard_manager;

        private InputMethod input_method;

        public WindowTracker? window_tracker { get; private set; }

        private WindowMover window_mover;

        private FilterManager filter_manager;

        private NotificationsManager notifications_manager;

        private ScreenshotManager screenshot_manager;

        /**
         * Allow to zoom in/out the entire desktop.
         */
        private Zoom? zoom = null;

        private Clutter.Actor? tile_preview;

        private DaemonManager daemon_manager;

        private WindowMenuManager window_menu_manager;

        private NotificationStack notification_stack;

        private LockScreenManager lock_screen_manager;

        private Gee.LinkedList<ModalProxy> modal_stack = new Gee.LinkedList<ModalProxy> ();

        internal signal void modal_changed (bool is_modal);

        private Gee.HashSet<Meta.WindowActor> minimizing = new Gee.HashSet<Meta.WindowActor> ();
        private Gee.HashSet<Meta.WindowActor> mapping = new Gee.HashSet<Meta.WindowActor> ();
        private Gee.HashSet<Meta.WindowActor> destroying = new Gee.HashSet<Meta.WindowActor> ();
        private Gee.HashSet<Meta.WindowActor> unminimizing = new Gee.HashSet<Meta.WindowActor> ();
        private Gee.HashMap<Meta.WindowActor, SizeChangeInfo> pending_size_change = new Gee.HashMap<Meta.WindowActor, SizeChangeInfo> ();
        private Gee.HashSet<Meta.WindowActor> changing_size = new Gee.HashSet<Meta.WindowActor> ();

        private class EmergeRequest : Object {
            public Graphene.Point origin;
            public bool continue_drag = false;
            public bool has_rect = false;
            public bool maximize = false;
            public bool snapped = false;
            public int target_monitor = -1;
            public Mtk.Rectangle preview_rect = {};
            public Mtk.Rectangle target_rect = {};
            public DockPullPreviewActor? preview_actor = null;
        }

        private class PendingEmergeMatch : Object {
            public Graphene.Point origin;
            public bool continue_drag = false;
            public bool has_rect = false;
            public bool maximize = false;
            public bool snapped = false;
            public int target_monitor = -1;
            public Mtk.Rectangle preview_rect = {};
            public Mtk.Rectangle target_rect = {};
            public DockPullPreviewActor? preview_actor = null;
            public int64 created_us = 0;
        }

        private Gee.HashSet<Meta.WindowActor> emerging = new Gee.HashSet<Meta.WindowActor> ();
        private Gee.HashSet<Meta.Window> emerge_suppress_size_change = new Gee.HashSet<Meta.Window> ();
        private GLib.HashTable<Meta.Window, EmergeRequest> emerge_origins =
            new GLib.HashTable<Meta.Window, EmergeRequest> (direct_hash, direct_equal);

        private struct GenieTargetInfo {
            float x;
            float y;
            float icon_size;
        }

        private GLib.HashTable<Meta.Window, GenieTargetInfo?> genie_targets =
            new GLib.HashTable<Meta.Window, GenieTargetInfo?> (direct_hash, direct_equal);
        private const int64 PENDING_EMERGE_TTL_US = 5 * 1000 * 1000;
        private const uint PENDING_EMERGE_PREVIEW_TTL_MS = 3500;
        private const int64 PENDING_EMERGE_DRAG_TTL_US = 1500 * 1000;
        private const int64 DRAG_HANDOFF_MAX_WAIT_US = 180 * 1000;
        private const uint DRAG_HANDOFF_POLL_MS = 12;
        private string? pending_emerge_app_id = null;
        private Graphene.Point pending_emerge_point = {};
        private bool pending_emerge_has_rect = false;
        private bool pending_emerge_maximize = false;
        private bool pending_emerge_snapped = false;
        private int pending_emerge_target_monitor = -1;
        private Mtk.Rectangle pending_emerge_preview_rect = {};
        private Mtk.Rectangle pending_emerge_target_rect = {};
        private DockPullPreviewActor? pending_emerge_preview_actor = null;
        private uint pending_emerge_timeout_id = 0;
        private int64 pending_emerge_created_us = 0;
        private int64 pending_emerge_deadline_us = 0;
        private bool pending_emerge_continue_drag = false;
        private uint drag_handoff_timeout_id = 0;
        private unowned Meta.Window? drag_handoff_window = null;
        private bool has_active_wm_grab = false;

        private GLib.Settings behavior_settings;

        private Gee.Map<Meta.Window, WindowGroup> overridden_window_group = new Gee.HashMap<Meta.Window, WindowGroup> ();

        private bool display_closing = false;

        construct {
            behavior_settings = new GLib.Settings ("io.elementary.desktop.wm.behavior");

            //Make it start watching the settings daemon bus
            Drawing.StyleManager.get_instance ();
        }

        public override void start () {
            get_display ().closing.connect (() => {
                display_closing = true;
            });

            input_method = new InputMethod (get_display ());
#if HAS_MUTTER47
            Utils.get_clutter_backend_from_display (get_display ()).set_input_method (input_method);
#else
            Clutter.get_default_backend ().set_input_method (input_method);
#endif
            ShellClientsManager.init (this, input_method);
            BlurManager.init (this);
            daemon_manager = new DaemonManager (get_display ());
            window_menu_manager = new WindowMenuManager (this, daemon_manager);

            show_stage ();

            init_a11y ();

            AccessDialog.watch_portal ();


            filter_manager = new FilterManager (this);
            notifications_manager = new NotificationsManager ();
            screenshot_manager = new ScreenshotManager (this, notifications_manager, filter_manager);
            DBus.init (this, notifications_manager, screenshot_manager, layout_manager.window_overview);

            unowned Meta.Display display = get_display ();
#if !HAS_MUTTER51
            display.gl_video_memory_purged.connect (() => {
                Meta.Background.refresh_all ();
            });
#endif

            display.notify["focus-window"].connect (on_focus_window_changed);

#if WITH_SYSTEMD
            if (Meta.Util.is_wayland_compositor ()) {
                display.init_xserver.connect ((task) => {
                    start_x11_services.begin (task);
                    return true;
                });
            }
#endif
        }

#if WITH_SYSTEMD
        private async void start_x11_services (GLib.Task task) {
            try {
                var session_bus = yield GLib.Bus.@get (GLib.BusType.SESSION);
                yield session_bus.call (
                    "org.freedesktop.systemd1",
                    "/org/freedesktop/systemd1",
                    "org.freedesktop.systemd1.Manager",
                    "StartUnit",
                    new GLib.Variant ("(ss)", "gnome-session-x11-services-ready.target", "fail"),
                    new GLib.VariantType ("(o)"),
                    GLib.DBusCallFlags.NONE,
                    -1
                );
            } catch (Error e) {
                critical (e.message);
            } finally {
                task.return_boolean (true);
            }
        }
#endif

        private void show_stage () {
            unowned Meta.Display display = get_display ();

            WindowListener.init (display);
            keyboard_manager = new KeyboardManager (display);
            window_tracker = new WindowTracker ();
            WindowStateSaver.init (window_tracker);
            window_tracker.init (display);
            WindowAttentionTracker.init (display);
            window_mover = new WindowMover (display, WindowListener.get_default ());

            notification_stack = new NotificationStack (display);

            unowned var laters = display.get_compositor ().get_laters ();
            laters.add (Meta.LaterType.BEFORE_REDRAW, () => {
                WorkspaceManager.init (this);
                return false;
            });

            /* First create the layout manager. That will set up the initial structure
               with the stage and UI group that we need for the properties on the WM */
            layout_manager = new LayoutManager (display, daemon_manager);

            stage = layout_manager.stage;
            ui_group = layout_manager.ui_group;
            window_group = layout_manager.window_group;
            top_window_group = layout_manager.top_window_group;
            background_group = layout_manager.background_group;

            // Initialize plugins. The layout manager will get overridden components from the
            // plugin manager
            unowned var plugin_manager = PluginManager.get_default ();
            plugin_manager.initialize (this);
            plugin_manager.regions_changed.connect (update_input_area);

            /* Then once we have the layout structures that we expose to widgets
               and initialized the plugins, init the rest of the UI */
            layout_manager.init_ui (this);

            lock_screen_manager = new LockScreenManager (layout_manager.lock_screen);

            screensaver = new ScreenSaverManager (layout_manager.session_locker);
            // Due to a bug which enables access to the stage when using multiple monitors
            // in the screensaver, we have to listen for changes and make sure the input area
            // is set to NONE when we are in locked mode
            screensaver.active_changed.connect (update_input_area);

            /*keybindings*/
            var keybinding_settings = new GLib.Settings ("io.elementary.desktop.wm.keybindings");

            display.add_keybinding ("switch-to-workspace-first", keybinding_settings, IGNORE_AUTOREPEAT, handle_switch_to_workspace_end);
            display.add_keybinding ("switch-to-workspace-last", keybinding_settings, IGNORE_AUTOREPEAT, handle_switch_to_workspace_end);
            display.add_keybinding ("move-to-workspace-first", keybinding_settings, IGNORE_AUTOREPEAT, handle_move_to_workspace_end);
            display.add_keybinding ("move-to-workspace-last", keybinding_settings, IGNORE_AUTOREPEAT, handle_move_to_workspace_end);
            display.add_keybinding ("cycle-workspaces-next", keybinding_settings, NONE, handle_cycle_workspaces);
            display.add_keybinding ("cycle-workspaces-previous", keybinding_settings, NONE, handle_cycle_workspaces);
            display.add_keybinding ("panel-main-menu", keybinding_settings, IGNORE_AUTOREPEAT, handle_applications_menu);

            display.add_keybinding ("toggle-multitasking-view", keybinding_settings, IGNORE_AUTOREPEAT, layout_manager.multitasking_view.toggle);

            display.add_keybinding ("expose-all-windows", keybinding_settings, IGNORE_AUTOREPEAT, layout_manager.window_overview.toggle);

            display.overlay_key.connect (() => {
                // Showing panels in fullscreen is broken in X11
                if (InternalUtils.get_x11_in_fullscreen (display) &&
                    behavior_settings.get_string ("overlay-action") == OPEN_APPLICATIONS_MENU
                ) {
                    return;
                }

                launch_action (ActionKeys.OVERLAY_ACTION);
            });

            Meta.KeyBinding.set_custom_handler ("toggle-recording", () => {
                launch_action (ActionKeys.TOGGLE_RECORDING_ACTION);
            });

            Meta.KeyBinding.set_custom_handler ("switch-to-workspace-up", () => {});
            Meta.KeyBinding.set_custom_handler ("switch-to-workspace-down", () => {});
            Meta.KeyBinding.set_custom_handler ("switch-to-workspace-left", handle_switch_to_workspace);
            Meta.KeyBinding.set_custom_handler ("switch-to-workspace-right", handle_switch_to_workspace);

            Meta.KeyBinding.set_custom_handler ("move-to-workspace-up", () => {});
            Meta.KeyBinding.set_custom_handler ("move-to-workspace-down", () => {});
            Meta.KeyBinding.set_custom_handler ("move-to-workspace-left", handle_move_to_workspace);
            Meta.KeyBinding.set_custom_handler ("move-to-workspace-right", handle_move_to_workspace);

            for (int i = 1; i < 13; i++) {
                Meta.KeyBinding.set_custom_handler ("switch-to-workspace-%d".printf (i), handle_switch_to_workspace);
                Meta.KeyBinding.set_custom_handler ("move-to-workspace-%d".printf (i), handle_move_to_workspace);
            }

            hot_corner_manager = new HotCornerManager (this, behavior_settings);
            hot_corner_manager.on_configured.connect (update_input_area);
            hot_corner_manager.configure ();

            zoom = new Zoom (this);

            update_input_area ();

            var scroll_action = new SuperScrollAction (display);
            scroll_action.triggered.connect (handle_super_scroll);
            stage.add_action_full ("wm-super-scroll-action", CAPTURE, scroll_action);

            display.window_created.connect ((window) =>
                InternalUtils.wait_for_window_actor_visible (window, check_window_group)
            );
            display.grab_op_begin.connect (() => {
                has_active_wm_grab = true;
            });
            display.grab_op_end.connect (() => {
                has_active_wm_grab = false;
            });
            display.window_entered_monitor.connect ((mon, w) => {
                genie_targets.remove (w);
            });

            stage.show ();

            plugin_manager.load_waiting_plugins ();

            Idle.add (() => {
                // let the session manager move to the next phase
#if WITH_SYSTEMD
                Systemd.Daemon.notify (true, "READY=1");
#endif
                display.get_context ().notify_ready ();
                return GLib.Source.REMOVE;
            });
        }

        private void init_a11y () {
            if (!Clutter.get_accessibility_enabled ()) {
                warning ("Clutter has no accessibility enabled");
                return;
            }

            string[] args = {};
            unowned string[] _args = args;
            AtkBridge.adaptor_init (ref _args);
        }

        public void launch_action (string action_key) {
            try {
                var action = behavior_settings.get_string (action_key);
                if (action != null) {
                    Process.spawn_command_line_async (action);
                }
            } catch (Error e) {
                warning (e.message);
            }
        }


        private bool handle_super_scroll (uint32 timestamp, double dx, double dy) {
            if (behavior_settings.get_enum ("super-scroll-action") != 1) {
                return Clutter.EVENT_PROPAGATE;
            }

            var d = dx.abs () > dy.abs () ? dx : dy;

            if (d > 0) {
                switch_to_next_workspace (Meta.MotionDirection.RIGHT, timestamp);
            } else if (d < 0) {
                switch_to_next_workspace (Meta.MotionDirection.LEFT, timestamp);
            }

            return Clutter.EVENT_STOP;
        }

        private void handle_cycle_workspaces (Meta.Display display, Meta.Window? window, Clutter.KeyEvent? event,
            Meta.KeyBinding binding) {
            var direction = (binding.get_name () == "cycle-workspaces-next" ? 1 : -1);
            unowned var manager = display.get_workspace_manager ();
            var active_workspace_index = manager.get_active_workspace_index ();
            var index = active_workspace_index + direction;

            if (index < 0) {
                index = manager.get_n_workspaces () - 2;
            } else if (index > manager.get_n_workspaces () - 2) {
                index = 0;
            }

            if (active_workspace_index != index) {
                var timestamp = event != null ? event.get_time () : Meta.CURRENT_TIME;
                manager.get_workspace_by_index (index).activate (timestamp);
            } else {
                InternalUtils.bell_notify (display);
            }
        }

        private void handle_move_to_workspace (Meta.Display display, Meta.Window? window,
            Clutter.KeyEvent? event, Meta.KeyBinding binding) {
            if (window == null) {
                return;
            }

            unowned var name = binding.get_name () ;
            unowned var workspace_manager = display.get_workspace_manager ();
            unowned var active_workspace = workspace_manager.get_active_workspace ();
            unowned Meta.Workspace? target_workspace = null;

            if (name == "move-to-workspace-left" || name == "move-to-workspace-right") {
                var direction = (name == "move-to-workspace-left" ? Meta.MotionDirection.LEFT : Meta.MotionDirection.RIGHT);
                target_workspace = active_workspace.get_neighbor (direction);
            } else {
                var workspace_number = int.parse (name.offset ("move-to-workspace-".length)) - 1;
                var workspace_index = workspace_number.clamp (0, workspace_manager.n_workspaces - 1);

                target_workspace = workspace_manager.get_workspace_by_index (workspace_index);
            }

            if (target_workspace != null) {
                var timestamp = event != null ? event.get_time () : Meta.CURRENT_TIME;
                move_window (window, target_workspace, timestamp);
            }
        }

        private void handle_move_to_workspace_end (Meta.Display display, Meta.Window? window,
            Clutter.KeyEvent? event, Meta.KeyBinding binding) {
            if (window == null) {
                return;
            }

            var timestamp = event != null ? event.get_time (): Meta.CURRENT_TIME;
            unowned Meta.WorkspaceManager manager = display.get_workspace_manager ();
            var index = (binding.get_name () == "move-to-workspace-first" ? 0 : manager.get_n_workspaces () - 1);
            unowned var workspace = manager.get_workspace_by_index (index);
            window.change_workspace (workspace);
            workspace.activate_with_focus (window, timestamp);
        }

        private void handle_switch_to_workspace (Meta.Display display, Meta.Window? window,
            Clutter.KeyEvent? event, Meta.KeyBinding binding) {
            var timestamp = event != null ? event.get_time () : Meta.CURRENT_TIME;
            unowned var name = binding.get_name ();

            if (name == "switch-to-workspace-left" || name == "switch-to-workspace-right") {
                var direction = (name == "switch-to-workspace-left" ? Meta.MotionDirection.LEFT : Meta.MotionDirection.RIGHT);
                switch_to_next_workspace (direction, timestamp);
            } else {
                unowned var workspace_manager = get_display ().get_workspace_manager ();

                var workspace_number = int.parse (name.offset ("switch-to-workspace-".length)) - 1;
                var workspace_index = workspace_number.clamp (0, workspace_manager.n_workspaces - 1);

                var workspace = workspace_manager.get_workspace_by_index (workspace_index);
                if (workspace == null) {
                    return;
                }

                workspace.activate (timestamp);
            }
        }

        private void handle_switch_to_workspace_end (Meta.Display display, Meta.Window? window,
            Clutter.KeyEvent? event, Meta.KeyBinding binding) {
            unowned Meta.WorkspaceManager manager = display.get_workspace_manager ();
            var index = (binding.get_name () == "switch-to-workspace-first" ? 0 : manager.n_workspaces - 1);
            manager.get_workspace_by_index (index).activate (event != null ? event.get_time () : Meta.CURRENT_TIME);
        }

        private void handle_applications_menu (Meta.Display display, Meta.Window? window,
            Clutter.KeyEvent? event, Meta.KeyBinding binding) {
            launch_action (ActionKeys.PANEL_MAIN_MENU_ACTION);
        }

        /**
         * {@inheritDoc}
         */
        public void switch_to_next_workspace (Meta.MotionDirection direction, uint32 timestamp) {
            layout_manager.multitasking_view.switch_to_next_workspace (direction);
        }

        private void update_input_area () {
            unowned Meta.Display display = get_display ();

            if (screensaver != null) {
                try {
                    if (screensaver.get_active ()) {
                        InternalUtils.set_input_area (display, InputArea.NONE);
                        return;
                    }
                } catch (Error e) {
                    // the screensaver object apparently won't be null even though
                    // it is unavailable. This error will be thrown however, so we
                    // can just ignore it, because if it is thrown, the screensaver
                    // is unavailable.
                }
            }

            if (is_modal ()) {
                var area = layout_manager.multitasking_view.opened ? InputArea.MULTITASKING_VIEW : InputArea.FULLSCREEN;
                InternalUtils.set_input_area (display, area);
            } else {
                InternalUtils.set_input_area (display, InputArea.DEFAULT);
            }
        }

        /**
         * {@inheritDoc}
         */
        public void move_window (Meta.Window? window, Meta.Workspace workspace, uint32 timestamp) {
            if (window == null) {
                return;
            }

            unowned Meta.Display display = get_display ();
            unowned Meta.WorkspaceManager manager = display.get_workspace_manager ();

            unowned var active = manager.get_active_workspace ();

            // don't allow empty workspaces to be created by moving, if we have dynamic workspaces
            if (Utils.get_n_windows (active) == 1 && workspace.index () == manager.n_workspaces - 1) {
                InternalUtils.bell_notify (display);
                return;
            }

            // don't allow moving into non-existing workspaces
            if (active == workspace) {
                InternalUtils.bell_notify (display);
                return;
            }

            layout_manager.multitasking_view.move_window (window, workspace);
        }

        /**
         * {@inheritDoc}
         */
        public ModalProxy push_modal (Clutter.Actor actor, bool grab) {
            var proxy = new ModalProxy ();

            modal_stack.offer_head (proxy);

            if (grab) {
                proxy.grab = stage.grab (actor);
            }

            on_focus_window_changed ();

            // modal already active
            if (modal_stack.size >= 2) {
                return proxy;
            }

            update_input_area ();

#if HAS_MUTTER48
            get_display ().get_compositor ().disable_unredirect ();
#else
            get_display ().disable_unredirect ();
#endif
            modal_changed (true);
            return proxy;
        }

        /**
         * {@inheritDoc}
         */
        public void pop_modal (ModalProxy proxy) {
            if (!modal_stack.remove (proxy)) {
                warning ("Attempted to remove a modal proxy that was not in the stack");
                return;
            }

            if (display_closing) {
                return;
            }

            if (proxy.grab != null) {
                proxy.grab.dismiss ();
            }

            on_focus_window_changed ();

            if (is_modal ()) {
                return;
            }

            update_input_area ();

            unowned var display = get_display ();
#if HAS_MUTTER48
            display.get_compositor ().enable_unredirect ();
#else
            display.enable_unredirect ();
#endif
            display.focus_default_window (display.get_current_time ());
            modal_changed (false);
        }

        /**
         * {@inheritDoc}
         */
        public bool is_modal () {
            return !modal_stack.is_empty;
        }

        /**
         * {@inheritDoc}
         */
        public bool modal_proxy_valid (ModalProxy proxy) {
            return (proxy in modal_stack);
        }

        private void on_focus_window_changed () {
            unowned var display = get_display ();

            if (!is_modal () || modal_stack.peek_head ().grab != null || display.focus_window == null) {
                return;
            }

            if (overridden_window_group.has_key (display.focus_window)) {
                var overridden_group = overridden_window_group[display.focus_window];

                if (modal_stack.peek_head ().is_window_group_allowed (overridden_group)) {
                    return;
                }
            }

            display.unset_input_focus (display.get_current_time ());
        }

        private void dim_parent_window (Meta.Window window) {
            if (window.window_type != MODAL_DIALOG) {
                return;
            }

            unowned var transient = window.get_transient_for ();
            if (transient == null || transient == window) {
                warning ("No transient found");
                return;
            }

            unowned var transient_actor = (Meta.WindowActor) transient.get_compositor_private ();
            var dark_effect = new Clutter.BrightnessContrastEffect ();
            dark_effect.set_brightness (-0.4f);
            transient_actor.add_effect_with_name ("dim-parent", dark_effect);

            window.unmanaged.connect (() => {
                if (transient_actor != null && transient_actor.get_effect ("dim-parent") != null) {
                    transient_actor.remove_effect_by_name ("dim-parent");
                }
            });
        }

        /**
         * {@inheritDoc}
         */
        public void perform_action (ActionType type) {
            unowned var display = get_display ();
            unowned var current = display.get_focus_window ();

            switch (type) {
                case ActionType.SHOW_MULTITASKING_VIEW:
                    if (filter_action (MULTITASKING_VIEW)) {
                        break;
                    }

                    layout_manager.multitasking_view.toggle ();
                    break;
                case ActionType.MAXIMIZE_CURRENT:
                    if (current == null || current.window_type != Meta.WindowType.NORMAL || !current.can_maximize ())
                        break;

#if HAS_MUTTER49
                    if (current.is_maximized ()) {
                        current.unmaximize ();
                    } else {
                        current.maximize ();
                    }
#else
                    var maximize_flags = current.get_maximized ();
                    if (Meta.MaximizeFlags.VERTICAL in maximize_flags || Meta.MaximizeFlags.HORIZONTAL in maximize_flags)
                        current.unmaximize (Meta.MaximizeFlags.HORIZONTAL | Meta.MaximizeFlags.VERTICAL);
                    else
                        current.maximize (Meta.MaximizeFlags.HORIZONTAL | Meta.MaximizeFlags.VERTICAL);
#endif
                    break;
                case ActionType.HIDE_CURRENT:
                    if (current != null && current.window_type == Meta.WindowType.NORMAL)
                        current.minimize ();
                    break;
                case ActionType.START_MOVE_CURRENT:
                    warning ("Action START_MOVE_CURRENT is deprecated");
                    break;
                case ActionType.START_RESIZE_CURRENT:
                    warning ("Action START_RESIZE_CURRENT is deprecated");
                    break;
                case ActionType.TOGGLE_ALWAYS_ON_TOP_CURRENT:
                    if (current == null)
                        break;

                    if (current.is_above ())
                        current.unmake_above ();
                    else
                        current.make_above ();
                    break;
                case ActionType.TOGGLE_ALWAYS_ON_VISIBLE_WORKSPACE_CURRENT:
                    if (current == null)
                        break;

                    if (current.on_all_workspaces)
                        current.unstick ();
                    else
                        current.stick ();
                    break;
                case ActionType.SWITCH_TO_WORKSPACE_PREVIOUS:
                    if (filter_action (SWITCH_WORKSPACE)) {
                        break;
                    }

                    switch_to_next_workspace (Meta.MotionDirection.LEFT, Meta.CURRENT_TIME);
                    break;
                case ActionType.SWITCH_TO_WORKSPACE_NEXT:
                    if (filter_action (SWITCH_WORKSPACE)) {
                        break;
                    }

                    switch_to_next_workspace (Meta.MotionDirection.RIGHT, Meta.CURRENT_TIME);
                    break;
                case ActionType.MOVE_CURRENT_WORKSPACE_LEFT:
                    unowned var workspace_manager = get_display ().get_workspace_manager ();
                    unowned var active_workspace = workspace_manager.get_active_workspace ();
                    unowned var target_workspace = active_workspace.get_neighbor (Meta.MotionDirection.LEFT);
                    move_window (current, target_workspace, Meta.CURRENT_TIME);
                    break;
                case ActionType.MOVE_CURRENT_WORKSPACE_RIGHT:
                    unowned var workspace_manager = get_display ().get_workspace_manager ();
                    unowned var active_workspace = workspace_manager.get_active_workspace ();
                    unowned var target_workspace = active_workspace.get_neighbor (Meta.MotionDirection.RIGHT);
                    move_window (current, target_workspace, Meta.CURRENT_TIME);
                    break;
                case ActionType.CLOSE_CURRENT:
                    if (current != null && current.can_close ())
                        current.@delete (Meta.CURRENT_TIME);
                    break;
                case ActionType.OPEN_LAUNCHER:
                    launch_action (ActionKeys.PANEL_MAIN_MENU_ACTION);
                    break;
                case ActionType.WINDOW_OVERVIEW:
                    if (filter_action (WINDOW_OVERVIEW)) {
                        break;
                    }

                    layout_manager.window_overview.toggle ();
                    critical ("Window overview is deprecated");
                    break;
                case ActionType.WINDOW_OVERVIEW_ALL:
                    if (filter_action (WINDOW_OVERVIEW)) {
                        break;
                    }

                    layout_manager.window_overview.toggle ();
                    break;
                case ActionType.SWITCH_TO_WORKSPACE_LAST:
                    if (filter_action (SWITCH_WORKSPACE)) {
                        break;
                    }

                    unowned var manager = display.get_workspace_manager ();
                    unowned var workspace = manager.get_workspace_by_index (manager.get_n_workspaces () - 1);
                    workspace.activate (display.get_current_time ());
                    break;
                case ActionType.SCREENSHOT_CURRENT:
                    if (filter_action (SCREENSHOT_WINDOW)) {
                        break;
                    }

                    screenshot_manager.handle_screenshot_current_window_shortcut.begin (false);
                    break;
                default:
                    warning ("Trying to run unknown action");
                    break;
            }
        }

        public override void show_window_menu (Meta.Window window, Meta.WindowMenuType menu, int x, int y) {
            if (menu != WM) {
                warning ("Unsupported window menu type");
                return;
            }

            if (!Utils.get_window_is_normal (window) || NotificationStack.is_notification (window)) {
                return;
            }

            window_menu_manager.show_window_menu (window, x, y);
        }

        public override void show_tile_preview (Meta.Window window, Mtk.Rectangle tile_rect, int tile_monitor_number) {
            if (tile_preview == null) {
                tile_preview = new Clutter.Actor () {
                    background_color = Drawing.StyleManager.get_instance ().theme_accent_color,
                    opacity = 0
                };

                window_group.add_child (tile_preview);
            } else {
                float width, height, x, y;
                tile_preview.get_position (out x, out y);
                tile_preview.get_size (out width, out height);

                if ((tile_rect.width == width && tile_rect.height == height && tile_rect.x == x && tile_rect.y == y)
                    || tile_preview.get_transition ("size") != null) {
                    return;
                }
            }

            unowned Meta.WindowActor window_actor = window.get_compositor_private () as Meta.WindowActor;
            window_group.set_child_below_sibling (tile_preview, window_actor);

            var duration = Utils.get_animation_duration (AnimationDuration.SNAP / 2U);

            var rect = window.get_frame_rect ();
            tile_preview.set_position (rect.x, rect.y);
            tile_preview.set_size (rect.width, rect.height);
            tile_preview.show ();

            tile_preview.save_easing_state ();
            tile_preview.set_easing_mode (Clutter.AnimationMode.EASE_IN_OUT_QUAD);
            tile_preview.set_easing_duration (duration);
            tile_preview.opacity = 255U;
            tile_preview.set_position (tile_rect.x, tile_rect.y);
            tile_preview.set_size (tile_rect.width, tile_rect.height);
            tile_preview.restore_easing_state ();
        }

        public override void hide_tile_preview () {
            if (tile_preview != null) {
                tile_preview.remove_all_transitions ();
                tile_preview.opacity = 0U;
                tile_preview.hide ();
                tile_preview = null;
            }
        }

        public override void show_window_menu_for_rect (Meta.Window window, Meta.WindowMenuType menu, Mtk.Rectangle rect) {
            show_window_menu (window, menu, rect.x, rect.y);
        }

        /**
         * Tells the wm to place the {@link window} in the given {@link new_group} instead of the default
         * window group as determined by the wm.
         * The wm will also automatically place transient windows of {@link window} in the same group.
         */
        public void override_window_group (Meta.Window window, WindowGroup new_group) {
            overridden_window_group[window] = new_group;
            window.unmanaged.connect ((_window) => overridden_window_group.unset (_window));

            InternalUtils.wait_for_window_actor_visible (window, (actor) => {
                layout_manager.change_window_group (actor, new_group);

                // FIXME: workaround for https://github.com/elementary/dock/issues/537
                actor.set_scale (1.0, 1.0);
                actor.opacity = 255;
            });
        }

        private void check_window_group (Meta.WindowActor actor) {
            unowned var window = actor.get_meta_window ();

            if (overridden_window_group.has_key (window)) {
                /* We are already overridden so make sure to ignore it */
                return;
            }

            /* Check if we're a transient of a window with an overridden group and if so place there */
            window.foreach_ancestor ((ancestor) => {
                if (overridden_window_group.has_key (ancestor)) {
                    override_window_group (window, overridden_window_group[ancestor]);
                    return false;
                }

                return true;
            });

            if (overridden_window_group.has_key (window)) {
                /* We found an ancestor with an overridden group so we are now being placed in the same group */
                return;
            }

            if (SessionSettings.is_greeter ()) {
                /* If we are in the greeter only the lock screen group is visible,
                   so put everything there. This makes sure stuff like initial setup, keyboard layout overview
                   etc. are still visible */
                override_window_group (window, LOCK_SCREEN);
                return;
            }

            if (NotificationStack.is_notification (window)) {
                override_window_group (window, DESKTOP_SHELL);
                notification_stack.show_notification (actor);
            }

            // Workaround for X11 bug: https://github.com/elementary/gala/issues/2071
            if (window.window_type == MENU ||
                window.window_type == DROPDOWN_MENU ||
                window.window_type == POPUP_MENU ||
                window.window_type == TOOLTIP
            ) {
                layout_manager.change_window_group (actor, MENU);
            }

            // Workaround for X11 bug: https://github.com/elementary/dock/issues/479
            // Also elevate override-redirect Dock drag surfaces on X11 so dragged icons
            // are never occluded behind the Dock panel.
            if (!Meta.Util.is_wayland_compositor ()) {
                unowned var wm_class = window.get_wm_class ();
                bool is_dock_or_drag = window.is_override_redirect () &&
                    window.window_type == OVERRIDE_OTHER &&
                    wm_class != null &&
                    wm_class.ascii_casecmp ("io.elementary.dock") == 0;
                if (window.window_type == DND || is_dock_or_drag) {
                    unowned var feedback_group = get_display ().get_compositor ().get_feedback_group ();
                    InternalUtils.clutter_actor_reparent (actor, feedback_group);
                    feedback_group.set_child_above_sibling (actor, null);
                }
            }
        }

        /*
         * effects
         */

        // must wait for size_changed to get updated frame_rect
        // as which_change is not passed to size_changed, save it as instance variable
        public override void size_change (Meta.WindowActor actor, Meta.SizeChange which_change, Mtk.Rectangle old_frame_rect, Mtk.Rectangle old_buffer_rect) {
            if (actor.meta_window.window_type != NORMAL ||
                !Meta.Prefs.get_gnome_animations () ||
                actor in emerging ||
                emerge_origins.contains (actor.meta_window) ||
                emerge_suppress_size_change.contains (actor.meta_window)
            ) {
                size_change_completed (actor);
                return;
            }

            var snapshot = Utils.get_window_actor_snapshot (actor, old_frame_rect);

            if (snapshot == null) {
                size_change_completed (actor);
                return;
            }

            var info = new SizeChangeInfo (which_change, old_frame_rect, snapshot);
            pending_size_change[actor] = info;
        }

        // size_changed gets called after frame_rect has updated
        public override void size_changed (Meta.WindowActor actor) {
            SizeChangeInfo info;
            if (!pending_size_change.unset (actor, out info)) {
                return;
            }

            unowned var window = actor.get_meta_window ();
            var new_rect = window.get_frame_rect ();

            var old_rect = info.old_rect;

            switch (info.change) {
                case Meta.SizeChange.MAXIMIZE:
                case Meta.SizeChange.FULLSCREEN:
                    // don't animate resizing of two tiled windows with mouse drag
                    if (window.get_tile_match () != null && !window.maximized_horizontally) {
                        var old_end = old_rect.x + old_rect.width;
                        var new_end = new_rect.x + new_rect.width;

                        // a tiled window is just resized (and not moved) if its start_x or its end_x stays the same
                        if (old_rect.x == new_rect.x || old_end == new_end) {
                            break;
                        }
                    }

                    animate_size_change.begin (actor, old_rect, new_rect, info.snapshot);
                    break;
                case Meta.SizeChange.UNMAXIMIZE:
                case Meta.SizeChange.UNFULLSCREEN:
                    animate_size_change.begin (actor, old_rect, new_rect, info.snapshot);
                    break;
                default:
                    break;
            }

            size_change_completed (actor);
        }

        private async void animate_size_change (Meta.WindowActor actor, Mtk.Rectangle old_rect, Mtk.Rectangle new_rect, Clutter.Actor snapshot) {
            kill_window_effects (actor);

            changing_size.add (actor);

            snapshot.set_position (old_rect.x, old_rect.y);

            ui_group.add_child (snapshot);

            var snapshot_scale_x = (double) new_rect.width / old_rect.width;
            var snapshot_scale_y = (double) new_rect.height / old_rect.height;

            snapshot.save_easing_state ();
            snapshot.set_easing_mode (Clutter.AnimationMode.EASE_IN_OUT_QUAD);
            snapshot.set_easing_duration (AnimationDuration.SNAP);
            snapshot.set_position (new_rect.x, new_rect.y);
            snapshot.set_scale (snapshot_scale_x, snapshot_scale_y);
            snapshot.opacity = 0U;
            snapshot.restore_easing_state ();

            var actor_scale_x = (double) old_rect.width / new_rect.width;
            var actor_scale_y = (double) old_rect.height / new_rect.height;

            /* Since we scale the actor, the difference between the actor origin and where the content actually
               starts (i.e. the difference between buffer rect and frame rect origins) is now scaled too.
               Therefore calculate the position where the content starts (i.e. where the frame rect would be)
               at this size. With the snapshot we don't have this problem because when we take it, we clip it
               to the frame rect so the actor origin is always the content origin there. */

            var new_buffer_rect = actor.meta_window.get_buffer_rect ();

            var scaled_frame_rect_x = new_buffer_rect.x + (new_rect.x - new_buffer_rect.x) * actor_scale_x;
            var scaled_frame_rect_y = new_buffer_rect.y + (new_rect.y - new_buffer_rect.y) * actor_scale_y;

            var translation_x = (float) (old_rect.x - scaled_frame_rect_x);
            var translation_y = (float) (old_rect.y - scaled_frame_rect_y);

            actor.set_pivot_point (0.0f, 0.0f);

            var actor_transition_builder = new TransitionBuilder (actor, AnimationDuration.SNAP, EASE_IN_OUT_QUAD);
            actor_transition_builder.add_property_with_from ("scale-x", actor_scale_x, 1.0);
            actor_transition_builder.add_property_with_from ("scale-y", actor_scale_y, 1.0);
            actor_transition_builder.add_property_with_from ("translation-x", translation_x, 0.0f);
            actor_transition_builder.add_property_with_from ("translation-y", translation_y, 0.0f);

            yield actor_transition_builder.run ();

            ui_group.remove_child (snapshot);
            changing_size.remove (actor);
        }

        public void set_genie_target (Meta.Window window, float target_x, float target_y, float icon_size = 48.0f) {
            float clamped_size = icon_size > 0.0f ? icon_size.clamp (24.0f, 128.0f) : 48.0f;
            genie_targets[window] = GenieTargetInfo () {
                x = target_x,
                y = target_y,
                icon_size = clamped_size
            };
        }

        public void clear_genie_target (Meta.Window window) {
            genie_targets.remove (window);
        }

        private void resolve_genie_target (
            Meta.Window window,
            out float target_x,
            out float target_y,
            out float icon_w
        ) {
            unowned var display = get_display ();
            var monitor_index = window.get_monitor ();
            if (monitor_index < 0) {
                monitor_index = display.get_primary_monitor ();
            }
            var ui_scale = monitor_index >= 0
                ? Utils.get_ui_scaling_factor (display, monitor_index)
                : 1.0f;

            if (genie_targets.contains (window)) {
                var stored = genie_targets[window];
                if (stored != null) {
                    target_x = stored.x;
                    target_y = stored.y;
                    icon_w = stored.icon_size > 0.0f
                        ? stored.icon_size.clamp (24.0f, 128.0f)
                        : 48.0f;
                    return;
                }
            }

            Mtk.Rectangle icon = {};
            if (window.get_icon_geometry (out icon) && icon.width > 0 && icon.height > 0) {
                // Use window's own monitor UI scale before computing center so mixed-DPI monitors
                // never misclassify unscaled icon coordinates onto the wrong monitor.
                icon.x = Utils.scale_to_int (icon.x, ui_scale);
                icon.y = Utils.scale_to_int (icon.y, ui_scale);
                icon.width = Utils.scale_to_int (icon.width, ui_scale);
                icon.height = Utils.scale_to_int (icon.height, ui_scale);

                target_x = (float) icon.x + (float) icon.width * 0.5f;
                target_y = (float) icon.y + (float) icon.height * 0.5f;
                icon_w = Math.fmaxf ((float) icon.width, 24.0f).clamp (24.0f, 128.0f);
                return;
            }

            var mon_geom = display.get_monitor_geometry (monitor_index);
            target_x = (float) mon_geom.x + (float) mon_geom.width * 0.5f;
            target_y = (float) mon_geom.y + (float) mon_geom.height - 28.0f * ui_scale;
            icon_w = 48.0f * ui_scale;
        }

        private static void capture_pre_genie_offset (
            Meta.WindowActor actor,
            out float box_x_off,
            out float box_y_off
        ) {
            box_x_off = 0.0f;
            box_y_off = 0.0f;

            unowned var pv = actor.get_paint_volume ();
            if (pv != null && pv.get_width () > 1.0f && pv.get_height () > 1.0f) {
                var orig = pv.get_origin ();
                box_x_off = orig.x;
                box_y_off = orig.y;
            }
        }

        private static void cleanup_genie_effect (Meta.WindowActor actor) {
            var effect = actor.get_effect (GenieEffect.EFFECT_NAME) as GenieEffect;
            if (effect != null) {
                effect.cancel ();
                if (effect.get_actor () == actor) {
                    actor.remove_effect (effect);
                }
            }
        }

        private static void attach_genie_effect_outermost (Meta.WindowActor actor, GenieEffect genie_effect) {
            // Place GenieEffect first in the effect chain so it wraps any existing offscreen
            // effects (such as gala-rounded-corners) instead of being clipped by their FBO bounds.
            var existing = new Gee.ArrayList<Clutter.Effect> ();
            foreach (unowned Clutter.Effect fx in actor.get_effects ()) {
                if (fx != genie_effect && fx.name != GenieEffect.EFFECT_NAME) {
                    existing.add (fx);
                }
            }

            foreach (var fx in existing) {
                actor.remove_effect (fx);
            }

            actor.add_effect_with_name (GenieEffect.EFFECT_NAME, genie_effect);

            foreach (var fx in existing) {
                if (fx.name != null && fx.name != "") {
                    actor.add_effect_with_name (fx.name, fx);
                } else {
                    actor.add_effect (fx);
                }
            }
        }

        public override void minimize (Meta.WindowActor actor) {
            animate_minimize.begin (actor);
        }

        private async void animate_minimize (Meta.WindowActor actor) {
            unowned var window = actor.meta_window;
            discard_emerge_origin (window);

            if (window.window_type != NORMAL || !Meta.Prefs.get_gnome_animations ()) {
                cleanup_genie_effect (actor);
                minimize_completed (actor);
                return;
            }

            double start_progress = 0.0;
            var existing_genie = actor.get_effect (GenieEffect.EFFECT_NAME) as GenieEffect;
            if (existing_genie != null && existing_genie.progress > 0.01 && existing_genie.progress < 0.99) {
                start_progress = existing_genie.progress;
            }

            kill_window_effects (actor);
            minimizing.add (actor);

            float target_x, target_y, icon_w;
            resolve_genie_target (window, out target_x, out target_y, out icon_w);

            float box_x_off, box_y_off;
            capture_pre_genie_offset (actor, out box_x_off, out box_y_off);

            actor.opacity = 255U;
            actor.set_scale (1.0, 1.0);
            actor.translation_x = 0.0f;
            actor.translation_y = 0.0f;
            actor.set_pivot_point (0.0f, 0.0f);

            var duration = (uint) Math.round ((double) GenieEffect.MINIMIZE_DURATION_MS * (1.0 - start_progress));
            if (duration < 60) {
                duration = 60;
            }

            var genie = new GenieEffect (target_x, target_y, icon_w, box_x_off, box_y_off, start_progress);
            attach_genie_effect_outermost (actor, genie);

            yield genie.run_animation (start_progress, 1.0, duration);

            if (genie.get_actor () == actor) {
                actor.remove_effect (genie);
            }
            actor.set_pivot_point (0.0f, 0.0f);
            minimizing.remove (actor);
            minimize_completed (actor);
        }

        private static string strip_desktop_suffix (string id) {
            if (id.ascii_down ().has_suffix (".desktop")) {
                return id.slice (0, id.length - 8);
            }

            return id;
        }

        private static bool emerge_id_matches (string? candidate, string target_id) {
            if (candidate == null || candidate == "" || target_id == "") {
                return false;
            }

            return strip_desktop_suffix (candidate).ascii_casecmp (strip_desktop_suffix (target_id)) == 0;
        }

        private bool window_matches_emerge_app_id (Meta.Window window, string target_id) {
            if (window.is_override_redirect () || NotificationStack.is_notification (window)) {
                return false;
            }

            switch (window.window_type) {
                case Meta.WindowType.NORMAL:
                case Meta.WindowType.DIALOG:
                case Meta.WindowType.MODAL_DIALOG:
                case Meta.WindowType.UTILITY:
                    break;
                default:
                    return false;
            }

            unowned var shell_clients = ShellClientsManager.get_instance ();
            if (shell_clients != null && shell_clients.is_shell_window (window)) {
                return false;
            }

            if (window_tracker != null) {
                var tracked_app = window_tracker.get_app_for_window (window);
                if (tracked_app != null && emerge_id_matches (tracked_app.id, target_id)) {
                    return true;
                }
            }

            return emerge_id_matches (window.get_gtk_application_id (), target_id)
                || emerge_id_matches (window.get_sandboxed_app_id (), target_id)
                || emerge_id_matches (window.get_wm_class (), target_id)
                || emerge_id_matches (window.get_wm_class_instance (), target_id);
        }

        private unowned Meta.CursorTracker? get_wm_cursor_tracker () {
            unowned var display = get_display ();
            if (display == null) {
                return null;
            }

#if HAS_MUTTER48
            unowned var compositor = display.get_compositor ();
            if (compositor == null) {
                return null;
            }

            return compositor.get_backend ().get_cursor_tracker ();
#else
            return display.get_cursor_tracker ();
#endif
        }

        private static void unmaximize_window_for_drag (Meta.Window window) {
#if HAS_MUTTER49
            if (window.is_maximized ()) {
                window.unmaximize ();
            }
#else
            var max_flags = window.get_maximized ();
            if (Meta.MaximizeFlags.HORIZONTAL in max_flags || Meta.MaximizeFlags.VERTICAL in max_flags) {
                window.unmaximize (Meta.MaximizeFlags.HORIZONTAL | Meta.MaximizeFlags.VERTICAL);
            }
#endif
        }

        private static void maximize_window_both (Meta.Window window) {
            if (!window.can_maximize ()) {
                return;
            }
#if HAS_MUTTER49
            if (!window.is_maximized ()) {
                window.maximize ();
            }
#else
            var max_flags = window.get_maximized ();
            if (!(Meta.MaximizeFlags.HORIZONTAL in max_flags && Meta.MaximizeFlags.VERTICAL in max_flags)) {
                window.maximize (Meta.MaximizeFlags.BOTH);
            }
#endif
        }

        private static void apply_drop_target_rect (Meta.Window window, Mtk.Rectangle target_rect, int target_monitor = -1) {
            if (target_monitor >= 0 && window.get_monitor () != target_monitor) {
                window.move_to_monitor (target_monitor);
            }

            if (window.allows_resize () && window.allows_move ()) {
                window.move_resize_frame (false, target_rect.x, target_rect.y, target_rect.width, target_rect.height);
            } else if (window.allows_move ()) {
                var frame = window.get_frame_rect ();
                int w = frame.width > 0 ? frame.width : target_rect.width;
                int h = frame.height > 0 ? frame.height : target_rect.height;
                int cx = target_rect.x + (target_rect.width - w) / 2;
                int cy = target_rect.y + (target_rect.height - h) / 2;
                window.move_frame (false, cx, cy);
            }
        }

        private static void apply_drop_maximize (Meta.Window window, Mtk.Rectangle work_area, int target_monitor) {
            if (!window.can_maximize ()) {
                unmaximize_window_for_drag (window);
                apply_drop_target_rect (window, work_area, target_monitor);
                return;
            }

            bool needs_monitor_move = target_monitor >= 0 && window.get_monitor () != target_monitor;
            if (needs_monitor_move) {
                unmaximize_window_for_drag (window);
                window.move_to_monitor (target_monitor);
            }

            if (window.allows_move ()) {
                var frame = window.get_frame_rect ();
                bool outside_wa = frame.width <= 0 || frame.height <= 0 ||
                    frame.x < work_area.x || frame.x >= work_area.x + work_area.width ||
                    frame.y < work_area.y || frame.y >= work_area.y + work_area.height;
                if (needs_monitor_move || outside_wa) {
                    int w = frame.width > 0 ? int.min (frame.width, work_area.width) : work_area.width;
                    int h = frame.height > 0 ? int.min (frame.height, work_area.height) : work_area.height;
                    int nx = work_area.x + int.max (0, (work_area.width - w) / 2);
                    int ny = work_area.y + int.max (0, (work_area.height - h) / 2);
                    window.move_frame (false, nx, ny);
                }
            }

            maximize_window_both (window);
        }

        private static void dismiss_emerge_preview (DockPullPreviewActor? preview, bool snapped) {
            if (preview == null) {
                return;
            }
            if (snapped) {
                preview.play_snap_fade_out (180);
            } else {
                preview.play_morph_fade_out ();
            }
        }

        private static void position_window_under_cursor (Meta.Window window, float cursor_x, float cursor_y) {
            if (!window.allows_move ()) {
                return;
            }

            var frame = window.get_frame_rect ();
            if (frame.width <= 0 || frame.height <= 0) {
                return;
            }

            int grab_off_x = frame.width / 2;
            int grab_off_y = int.min (24, frame.height / 4);
            window.move_frame (false, (int) Math.round (cursor_x) - grab_off_x, (int) Math.round (cursor_y) - grab_off_y);
        }

        private void discard_emerge_origin (Meta.Window window) {
            var req = emerge_origins[window];
            if (req != null) {
                if (req.preview_actor != null) {
                    var preview = req.preview_actor;
                    req.preview_actor = null;
                    dismiss_emerge_preview (preview, req.snapped || req.maximize);
                }
                emerge_origins.remove (window);
            }
            emerge_suppress_size_change.remove (window);
        }

        private void clear_pending_emerge (bool dismiss_preview = true) {
            if (pending_emerge_timeout_id != 0) {
                Source.remove (pending_emerge_timeout_id);
                pending_emerge_timeout_id = 0;
            }

            if (dismiss_preview && pending_emerge_preview_actor != null) {
                var preview = pending_emerge_preview_actor;
                pending_emerge_preview_actor = null;
                preview.play_cancel_collapse ();
            } else {
                pending_emerge_preview_actor = null;
            }

            pending_emerge_app_id = null;
            pending_emerge_created_us = 0;
            pending_emerge_deadline_us = 0;
            pending_emerge_continue_drag = false;
            pending_emerge_has_rect = false;
            pending_emerge_maximize = false;
            pending_emerge_snapped = false;
            pending_emerge_target_monitor = -1;
        }

        private void cancel_drag_grab_handoff (Meta.Window? only_for_window = null) {
            if (only_for_window != null && drag_handoff_window != only_for_window) {
                return;
            }

            if (drag_handoff_timeout_id != 0) {
                Source.remove (drag_handoff_timeout_id);
                drag_handoff_timeout_id = 0;
            }
            drag_handoff_window = null;
        }

        private void schedule_drag_grab_handoff (Meta.Window window) {
            cancel_drag_grab_handoff ();
            if (!window.allows_move ()) {
                return;
            }

            drag_handoff_window = window;
            int64 deadline_us = GLib.get_monotonic_time () + DRAG_HANDOFF_MAX_WAIT_US;

            drag_handoff_timeout_id = Timeout.add (DRAG_HANDOFF_POLL_MS, () => {
                if (drag_handoff_window != window) {
                    drag_handoff_timeout_id = 0;
                    return Source.REMOVE;
                }

                if (GLib.get_monotonic_time () > deadline_us) {
                    drag_handoff_timeout_id = 0;
                    drag_handoff_window = null;
                    return Source.REMOVE;
                }

                unowned var cursor_tracker = get_wm_cursor_tracker ();
                if (cursor_tracker == null) {
                    drag_handoff_timeout_id = 0;
                    drag_handoff_window = null;
                    return Source.REMOVE;
                }

                Graphene.Point cur_pos;
                Clutter.ModifierType mods;
                cursor_tracker.get_pointer (out cur_pos, out mods);

                if ((mods & Clutter.ModifierType.BUTTON1_MASK) == 0) {
                    drag_handoff_timeout_id = 0;
                    drag_handoff_window = null;
                    return Source.REMOVE;
                }

                if (window.minimized || window.get_compositor_private () == null || !window.allows_move ()) {
                    return Source.CONTINUE;
                }

                if (has_active_wm_grab) {
                    return Source.CONTINUE;
                }

                position_window_under_cursor (window, cur_pos.x, cur_pos.y);

                unowned var display = get_display ();
                var timestamp = display.get_current_time ();
#if HAS_MUTTER49
                var sprite = Utils.get_clutter_backend_from_display (display).get_pointer_sprite (stage);
                bool started = window.begin_grab_op (Meta.GrabOp.MOVING, sprite, timestamp, cur_pos);
#elif HAS_MUTTER47
                var device = Utils.get_clutter_backend_from_display (display).get_default_seat ().get_pointer ();
                bool started = window.begin_grab_op (Meta.GrabOp.MOVING, device, null, timestamp, cur_pos);
#else
                var device = Clutter.get_default_backend ().get_default_seat ().get_pointer ();
                bool started = window.begin_grab_op (Meta.GrabOp.MOVING, device, null, timestamp, cur_pos);
#endif
                if (started) {
                    drag_handoff_timeout_id = 0;
                    drag_handoff_window = null;
                    return Source.REMOVE;
                }

                return Source.CONTINUE;
            });
        }

        private PendingEmergeMatch? consume_pending_emerge_for_window (Meta.Window window) {
            if (pending_emerge_app_id == null) {
                return null;
            }

            if (GLib.get_monotonic_time () > pending_emerge_deadline_us) {
                clear_pending_emerge (true);
                return null;
            }

            if (!window_matches_emerge_app_id (window, pending_emerge_app_id)) {
                return null;
            }

            var match = new PendingEmergeMatch () {
                origin = pending_emerge_point,
                continue_drag = pending_emerge_continue_drag,
                has_rect = pending_emerge_has_rect,
                maximize = pending_emerge_maximize,
                snapped = pending_emerge_snapped,
                target_monitor = pending_emerge_target_monitor,
                preview_rect = pending_emerge_preview_rect,
                target_rect = pending_emerge_target_rect,
                preview_actor = pending_emerge_preview_actor,
                created_us = pending_emerge_created_us
            };
            clear_pending_emerge (false);
            return match;
        }

        private void reset_emerge_actor_properties (Meta.WindowActor actor) {
            actor.translation_x = 0.0f;
            actor.translation_y = 0.0f;
            actor.set_scale (1.0, 1.0);
            actor.opacity = 255U;
            actor.set_pivot_point (0.0f, 0.0f);
        }

        private async void animate_emerge (Meta.WindowActor actor, Graphene.Point origin) {
            actor.remove_all_transitions ();
            actor.show ();
            actor.set_pivot_point (0.5f, 0.5f);

            var frame = actor.meta_window.get_frame_rect ();
            float cx = actor.width > 0.0f
                ? actor.x + actor.width * 0.5f
                : (float) frame.x + (float) frame.width * 0.5f;
            float cy = actor.height > 0.0f
                ? actor.y + actor.height * 0.5f
                : (float) frame.y + (float) frame.height * 0.5f;

            float dx = origin.x - cx;
            float dy = origin.y - cy;

            emerging.add (actor);

            var builder = new TransitionBuilder (actor, 250, Clutter.AnimationMode.EASE_OUT_EXPO);
            builder.add_property_with_from ("scale-x", 0.15, 1.0);
            builder.add_property_with_from ("scale-y", 0.15, 1.0);
            builder.add_property_with_from ("translation-x", dx, 0.0f);
            builder.add_property_with_from ("translation-y", dy, 0.0f);
            builder.add_property_with_from ("opacity", 48U, 255U);

            yield builder.run ();

            emerging.remove (actor);
            reset_emerge_actor_properties (actor);
        }

        private async void animate_emerge_maximize (Meta.WindowActor actor) {
            actor.remove_all_transitions ();
            actor.show ();
            actor.translation_x = 0.0f;
            actor.translation_y = 0.0f;
            actor.set_scale (1.0, 1.0);
            actor.set_pivot_point (0.5f, 0.5f);

            unowned var window = actor.meta_window;

            if (!Meta.Prefs.get_gnome_animations ()) {
                emerge_suppress_size_change.remove (window);
                reset_emerge_actor_properties (actor);
                return;
            }

            emerging.add (actor);

            var builder = new TransitionBuilder (actor, 220, Clutter.AnimationMode.EASE_OUT_QUAD);
            builder.add_property_with_from ("opacity", 100U, 255U);

            yield builder.run ();

            emerging.remove (actor);
            emerge_suppress_size_change.remove (window);
            reset_emerge_actor_properties (actor);
        }

        private async void animate_emerge_maximize_visible (Meta.WindowActor actor) {
            if (actor in emerging) {
                end_animation (ref emerging, actor);
            }

            yield animate_emerge_maximize (actor);
        }

        private async void animate_emerge_from_rect (
            Meta.WindowActor actor,
            Mtk.Rectangle preview_rect,
            Mtk.Rectangle target_rect,
            uint duration_ms = 340
        ) {
            actor.remove_all_transitions ();
            actor.show ();
            actor.set_pivot_point (0.5f, 0.5f);

            unowned var window = actor.meta_window;
            var frame = window.get_frame_rect ();

            int dst_x = target_rect.x;
            int dst_y = target_rect.y;
            int dst_w = target_rect.width;
            int dst_h = target_rect.height;

            if (!window.allows_resize () && frame.width > 0 && frame.height > 0) {
                dst_w = frame.width;
                dst_h = frame.height;
                if (!window.allows_move ()) {
                    dst_x = frame.x;
                    dst_y = frame.y;
                } else {
                    dst_x = target_rect.x + (target_rect.width - dst_w) / 2;
                    dst_y = target_rect.y + (target_rect.height - dst_h) / 2;
                }
            }

            float preview_cx = (float) preview_rect.x + (float) preview_rect.width * 0.5f;
            float preview_cy = (float) preview_rect.y + (float) preview_rect.height * 0.5f;
            float dst_cx = (float) dst_x + (float) dst_w * 0.5f;
            float dst_cy = (float) dst_y + (float) dst_h * 0.5f;

            float dx = preview_cx - dst_cx;
            float dy = preview_cy - dst_cy;
            double start_sx = ((double) preview_rect.width / (double) int.max (dst_w, 1)).clamp (0.12, 1.0);
            double start_sy = ((double) preview_rect.height / (double) int.max (dst_h, 1)).clamp (0.12, 1.0);

            if (!Meta.Prefs.get_gnome_animations ()) {
                emerge_suppress_size_change.remove (window);
                reset_emerge_actor_properties (actor);
                return;
            }

            emerging.add (actor);

            var builder = new TransitionBuilder (actor, duration_ms, Clutter.AnimationMode.EASE_OUT_EXPO);
            builder.add_property_with_from ("scale-x", start_sx, 1.0);
            builder.add_property_with_from ("scale-y", start_sy, 1.0);
            builder.add_property_with_from ("translation-x", dx, 0.0f);
            builder.add_property_with_from ("translation-y", dy, 0.0f);
            builder.add_property_with_from ("opacity", 80U, 255U);

            yield builder.run ();

            emerging.remove (actor);
            emerge_suppress_size_change.remove (window);
            reset_emerge_actor_properties (actor);
        }

        private async void animate_emerge_drag (Meta.WindowActor actor) {
            actor.remove_all_transitions ();
            actor.show ();
            actor.translation_x = 0.0f;
            actor.translation_y = 0.0f;
            actor.set_pivot_point (0.5f, 0.08f);

            emerging.add (actor);

            var builder = new TransitionBuilder (actor, 220, Clutter.AnimationMode.EASE_OUT_EXPO);
            builder.add_property_with_from ("scale-x", 0.16, 1.0);
            builder.add_property_with_from ("scale-y", 0.16, 1.0);
            builder.add_property_with_from ("opacity", 64U, 255U);

            yield builder.run ();

            emerging.remove (actor);
            reset_emerge_actor_properties (actor);
        }

        private async void animate_emerge_visible (Meta.WindowActor actor, Graphene.Point origin, bool continue_drag) {
            if (actor in emerging) {
                end_animation (ref emerging, actor);
            }

            if (continue_drag) {
                yield animate_emerge_drag (actor);
            } else {
                yield animate_emerge (actor, origin);
            }
        }

        private async void animate_emerge_from_rect_visible (
            Meta.WindowActor actor,
            Mtk.Rectangle preview_rect,
            Mtk.Rectangle target_rect,
            uint duration_ms = 340
        ) {
            if (actor in emerging) {
                end_animation (ref emerging, actor);
            }

            yield animate_emerge_from_rect (actor, preview_rect, target_rect, duration_ms);
        }

        public void register_pending_emerge (
            string app_id,
            float origin_x,
            float origin_y,
            bool continue_drag = false
        ) {
            clear_pending_emerge (true);

            if (app_id == "") {
                return;
            }

            var now_us = GLib.get_monotonic_time ();
            pending_emerge_app_id = app_id;
            pending_emerge_point = Graphene.Point () {
                x = origin_x,
                y = origin_y
            };
            pending_emerge_has_rect = false;
            pending_emerge_created_us = now_us;
            pending_emerge_deadline_us = now_us + PENDING_EMERGE_TTL_US;
            pending_emerge_continue_drag = continue_drag;
        }

        public void register_pending_emerge_rect (
            string app_id,
            Mtk.Rectangle preview_rect,
            Mtk.Rectangle target_rect,
            DockPullPreviewActor? preview_actor = null,
            bool maximize = false,
            bool snapped = false,
            int target_monitor = -1
        ) {
            clear_pending_emerge (true);

            if (app_id == "") {
                if (preview_actor != null) {
                    preview_actor.play_cancel_collapse ();
                }
                return;
            }

            var now_us = GLib.get_monotonic_time ();
            pending_emerge_app_id = app_id;
            pending_emerge_point = Graphene.Point () {
                x = (float) preview_rect.x + (float) preview_rect.width * 0.5f,
                y = (float) preview_rect.y + (float) preview_rect.height * 0.5f
            };
            pending_emerge_has_rect = true;
            pending_emerge_maximize = maximize;
            pending_emerge_snapped = snapped;
            pending_emerge_target_monitor = target_monitor;
            pending_emerge_preview_rect = preview_rect;
            pending_emerge_target_rect = target_rect;
            pending_emerge_preview_actor = preview_actor;
            pending_emerge_created_us = now_us;
            pending_emerge_deadline_us = now_us + (int64) PENDING_EMERGE_PREVIEW_TTL_MS * 1000;
            pending_emerge_continue_drag = false;

            pending_emerge_timeout_id = Timeout.add (PENDING_EMERGE_PREVIEW_TTL_MS, () => {
                pending_emerge_timeout_id = 0;
                clear_pending_emerge (true);
                return Source.REMOVE;
            });
        }

        public void emerge_window_from_rect (
            Meta.Window window,
            Mtk.Rectangle preview_rect,
            Mtk.Rectangle target_rect,
            DockPullPreviewActor? preview_actor = null,
            bool maximize = false,
            bool snapped = false,
            int target_monitor = -1
        ) {
            var time = get_display ().get_current_time ();

            emerge_suppress_size_change.add (window);
            if (maximize) {
                apply_drop_maximize (window, target_rect, target_monitor);
            } else {
                unmaximize_window_for_drag (window);
                apply_drop_target_rect (window, target_rect, target_monitor);
            }

            if (window.minimized) {
                discard_emerge_origin (window);
                emerge_suppress_size_change.add (window);
                emerge_origins[window] = new EmergeRequest () {
                    origin = Graphene.Point () {
                        x = (float) preview_rect.x + (float) preview_rect.width * 0.5f,
                        y = (float) preview_rect.y + (float) preview_rect.height * 0.5f
                    },
                    continue_drag = false,
                    has_rect = true,
                    maximize = maximize,
                    snapped = snapped,
                    target_monitor = target_monitor,
                    preview_rect = preview_rect,
                    target_rect = target_rect,
                    preview_actor = preview_actor
                };
                window.unminimize ();
                window.activate (time);
                return;
            }

            window.activate (time);
            dismiss_emerge_preview (preview_actor, snapped || maximize);

            unowned var actor = window.get_compositor_private () as Meta.WindowActor;
            if (actor != null) {
                if (maximize) {
                    animate_emerge_maximize_visible.begin (actor);
                } else {
                    uint morph_ms = snapped ? 260U : 340U;
                    animate_emerge_from_rect_visible.begin (actor, preview_rect, target_rect, morph_ms);
                }
            } else {
                emerge_suppress_size_change.remove (window);
            }
        }

        public void emerge_window_from_point (
            Meta.Window window,
            float origin_x,
            float origin_y,
            bool continue_drag = false
        ) {
            var origin = Graphene.Point () {
                x = origin_x,
                y = origin_y
            };
            var time = get_display ().get_current_time ();

            if (continue_drag) {
                unmaximize_window_for_drag (window);
                position_window_under_cursor (window, origin_x, origin_y);
            }

            if (window.minimized) {
                discard_emerge_origin (window);
                emerge_origins[window] = new EmergeRequest () {
                    origin = origin,
                    continue_drag = continue_drag,
                    has_rect = false
                };
                window.unminimize ();
                window.activate (time);
                if (continue_drag) {
                    schedule_drag_grab_handoff (window);
                }
                return;
            }

            window.activate (time);
            if (continue_drag) {
                schedule_drag_grab_handoff (window);
            }

            unowned var actor = window.get_compositor_private () as Meta.WindowActor;
            if (actor != null) {
                animate_emerge_visible.begin (actor, origin, continue_drag);
            }
        }

        public override void unminimize (Meta.WindowActor actor) {
            animate_unminimize.begin (actor);
        }

        private async void animate_unminimize (Meta.WindowActor actor) {
            actor.show ();

            unowned var window = actor.meta_window;
            EmergeRequest? emerge_req = null;
            if (emerge_origins.contains (window)) {
                emerge_req = emerge_origins[window];
                emerge_origins.remove (window);
            }

            if (emerge_req != null) {
                cleanup_genie_effect (actor);
                genie_targets.remove (window);
                unminimizing.add (actor);
                if (emerge_req.has_rect) {
                    var start_rect = emerge_req.preview_rect;
                    if (emerge_req.preview_actor != null) {
                        var preview = emerge_req.preview_actor;
                        emerge_req.preview_actor = null;
                        start_rect = preview.get_card_rect ();
                        dismiss_emerge_preview (preview, emerge_req.snapped || emerge_req.maximize);
                    }
                    if (emerge_req.maximize) {
                        apply_drop_maximize (window, emerge_req.target_rect, emerge_req.target_monitor);
                        yield animate_emerge_maximize (actor);
                    } else {
                        apply_drop_target_rect (window, emerge_req.target_rect, emerge_req.target_monitor);
                        uint morph_ms = emerge_req.snapped ? 260U : 340U;
                        yield animate_emerge_from_rect (actor, start_rect, emerge_req.target_rect, morph_ms);
                    }
                } else if (emerge_req.continue_drag) {
                    yield animate_emerge_drag (actor);
                } else {
                    yield animate_emerge (actor, emerge_req.origin);
                }
                unminimizing.remove (actor);
                unminimize_completed (actor);
                return;
            }

            bool in_overview = layout_manager != null && (
                (layout_manager.multitasking_view != null && layout_manager.multitasking_view.visible) ||
                (layout_manager.window_overview != null && layout_manager.window_overview.visible)
            );
            if (in_overview || window.window_type != NORMAL || !Meta.Prefs.get_gnome_animations ()) {
                cleanup_genie_effect (actor);
                genie_targets.remove (window);
                actor.opacity = 255U;
                actor.set_scale (1.0, 1.0);
                actor.translation_x = 0.0f;
                actor.translation_y = 0.0f;
                actor.set_pivot_point (0.0f, 0.0f);
                unminimize_completed (actor);
                return;
            }

            double start_progress = 1.0;
            var existing_genie = actor.get_effect (GenieEffect.EFFECT_NAME) as GenieEffect;
            if (existing_genie != null && existing_genie.progress > 0.01 && existing_genie.progress < 0.99) {
                start_progress = existing_genie.progress;
            }

            kill_window_effects (actor);
            unminimizing.add (actor);

            float target_x, target_y, icon_w;
            resolve_genie_target (window, out target_x, out target_y, out icon_w);

            float box_x_off, box_y_off;
            capture_pre_genie_offset (actor, out box_x_off, out box_y_off);

            actor.opacity = 255U;
            actor.set_scale (1.0, 1.0);
            actor.translation_x = 0.0f;
            actor.translation_y = 0.0f;
            actor.set_pivot_point (0.0f, 0.0f);

            var duration = (uint) Math.round ((double) GenieEffect.UNMINIMIZE_DURATION_MS * start_progress);
            if (duration < 60) {
                duration = 60;
            }

            var genie = new GenieEffect (target_x, target_y, icon_w, box_x_off, box_y_off, start_progress);
            attach_genie_effect_outermost (actor, genie);

            yield genie.run_animation (start_progress, 0.0, duration);

            if (genie.get_actor () == actor) {
                actor.remove_effect (genie);
            }
            actor.opacity = 255U;
            actor.set_scale (1.0, 1.0);
            actor.set_pivot_point (0.0f, 0.0f);
            genie_targets.remove (window);
            unminimizing.remove (actor);
            unminimize_completed (actor);
        }

        public override void map (Meta.WindowActor actor) {
            unowned var window = actor.get_meta_window ();

            WindowStateSaver.on_map (window);

            actor.remove_all_transitions ();
            actor.show ();

            // Notifications initial animation is handled by the notification stack
            if (NotificationStack.is_notification (window) || !Meta.Prefs.get_gnome_animations ()) {
                dim_parent_window (window);
                map_completed (actor);
                return;
            }

            animate_map.begin (actor);
        }

        private static bool matches_fast_utility_id (string? id) {
            if (id == null) {
                return false;
            }

            return id.ascii_casecmp ("io.elementary.pantheon.launcher") == 0
                || id.ascii_casecmp ("io.elementary.pantheon.clip") == 0;
        }

        private static bool is_fast_utility_popup (Meta.Window window) {
            return matches_fast_utility_id (window.get_gtk_application_id ())
                || matches_fast_utility_id (window.get_wm_class ())
                || matches_fast_utility_id (window.get_wm_class_instance ());
        }

        private async void animate_map (Meta.WindowActor actor) {
            var window = actor.meta_window;

            mapping.add (actor);

            PendingEmergeMatch? pending_emerge = consume_pending_emerge_for_window (window);
            if (pending_emerge != null) {
                if (pending_emerge.has_rect) {
                    if (multitasking_view != null && multitasking_view.opened) {
                        multitasking_view.close ();
                    }

                    emerge_suppress_size_change.add (window);

                    if (window.window_type == Meta.WindowType.MODAL_DIALOG || window.window_type == Meta.WindowType.DIALOG) {
                        dim_parent_window (window);
                    }

                    var start_rect = pending_emerge.preview_rect;
                    if (pending_emerge.preview_actor != null) {
                        var preview = pending_emerge.preview_actor;
                        pending_emerge.preview_actor = null;
                        start_rect = preview.get_card_rect ();
                        dismiss_emerge_preview (preview, pending_emerge.snapped || pending_emerge.maximize);
                    }

                    if (pending_emerge.maximize) {
                        apply_drop_maximize (window, pending_emerge.target_rect, pending_emerge.target_monitor);
                        yield animate_emerge_maximize (actor);
                    } else {
                        unmaximize_window_for_drag (window);
                        apply_drop_target_rect (window, pending_emerge.target_rect, pending_emerge.target_monitor);
                        uint morph_ms = pending_emerge.snapped ? 260U : 340U;
                        yield animate_emerge_from_rect (actor, start_rect, pending_emerge.target_rect, morph_ms);
                    }

                    mapping.remove (actor);
                    map_completed (actor);
                    return;
                }

                bool handoff_drag = false;
                if (pending_emerge.continue_drag &&
                    GLib.get_monotonic_time () - pending_emerge.created_us <= PENDING_EMERGE_DRAG_TTL_US
                ) {
                    unowned var cursor_tracker = get_wm_cursor_tracker ();
                    if (cursor_tracker != null) {
                        Graphene.Point cur_pos;
                        Clutter.ModifierType mods;
                        cursor_tracker.get_pointer (out cur_pos, out mods);
                        if ((mods & Clutter.ModifierType.BUTTON1_MASK) != 0 && window.allows_move ()) {
                            unmaximize_window_for_drag (window);
                            position_window_under_cursor (window, cur_pos.x, cur_pos.y);
                            schedule_drag_grab_handoff (window);
                            handoff_drag = true;
                        }
                    }
                }

                if (!handoff_drag && (window.maximized_vertically || window.maximized_horizontally)) {
                    var outer_rect = window.get_frame_rect ();
                    actor.set_position (outer_rect.x, outer_rect.y);
                }

                if (window.window_type == Meta.WindowType.MODAL_DIALOG || window.window_type == Meta.WindowType.DIALOG) {
                    dim_parent_window (window);
                }

                if (handoff_drag) {
                    yield animate_emerge_drag (actor);
                } else {
                    yield animate_emerge (actor, pending_emerge.origin);
                }
                mapping.remove (actor);
                map_completed (actor);
                return;
            }

            switch (window.window_type) {
                case Meta.WindowType.NORMAL:
                    if (window.maximized_vertically || window.maximized_horizontally) {
                        var outer_rect = window.get_frame_rect ();
                        actor.set_position (outer_rect.x, outer_rect.y);
                    }

                    if (is_fast_utility_popup (window)) {
                        actor.set_pivot_point (0.5f, 0.25f);

                        var builder = new TransitionBuilder (actor, 130, Clutter.AnimationMode.EASE_OUT_CUBIC);
                        builder.add_property_with_from ("opacity", 0U, 255U);
                        builder.add_property_with_from ("scale-x", 0.975, 1.0);
                        builder.add_property_with_from ("scale-y", 0.975, 1.0);
                        builder.add_property_with_from ("translation-y", 6.0f, 0.0f);
                        yield builder.run ();

                        actor.translation_y = 0.0f;
                        actor.set_scale (1.0, 1.0);
                        actor.set_pivot_point (0.0f, 0.0f);
                        break;
                    }

                    actor.set_pivot_point (0.5f, 1.0f);

                    var builder = new TransitionBuilder (actor, AnimationDuration.HIDE, EASE_OUT_EXPO);
                    builder.add_property_with_from ("scale-x", 0.01, 1.0);
                    builder.add_property_with_from ("scale-y", 0.1, 1.0);
                    builder.add_property_with_from ("opacity", 0U, 255U);
                    yield builder.run ();
                    break;

                case Meta.WindowType.MODAL_DIALOG:
                case Meta.WindowType.DIALOG:
                    dim_parent_window (window);
                    actor.set_pivot_point (0.5f, 0.5f);

                    var builder = new TransitionBuilder (actor, 200, EASE_OUT_QUAD);
                    builder.add_property_with_from ("scale-x", 1.05, 1.0);
                    builder.add_property_with_from ("scale-y", 1.05, 1.0);
                    builder.add_property_with_from ("opacity", 0U, 255U);
                    yield builder.run ();
                    break;

                default:
                    break;
            }

            mapping.remove (actor);
            map_completed (actor);
        }

        public override void destroy (Meta.WindowActor actor) {
            cancel_drag_grab_handoff (actor.meta_window);
            discard_emerge_origin (actor.meta_window);
            genie_targets.remove (actor.meta_window);
            cleanup_genie_effect (actor);
            actor.remove_all_transitions ();

            animate_destroy.begin (actor);
        }

        private async void animate_destroy (Meta.WindowActor actor) {
            var window = actor.meta_window;

            destroying.add (actor);

            switch (window.window_type) {
                case Meta.WindowType.NORMAL:
                    if (is_fast_utility_popup (window)) {
                        actor.set_pivot_point (0.5f, 0.25f);
                        actor.show ();

                        var builder = new TransitionBuilder (actor, 100, Clutter.AnimationMode.EASE_IN_CUBIC);
                        builder.add_property_with_from ("opacity", 255U, 0U);
                        builder.add_property_with_from ("scale-x", 1.0, 0.98);
                        builder.add_property_with_from ("scale-y", 1.0, 0.98);
                        builder.add_property_with_from ("translation-y", 0.0f, 4.0f);
                        yield builder.run ();

                        actor.translation_y = 0.0f;
                        actor.set_scale (1.0, 1.0);
                        actor.set_pivot_point (0.0f, 0.0f);
                        Utils.clear_window_cache (window);
                        break;
                    }

                    actor.set_pivot_point (0.5f, 0.5f);
                    actor.show ();

                    var builder = new TransitionBuilder (actor, AnimationDuration.CLOSE, LINEAR);
                    builder.add_property ("scale-x", 0.8);
                    builder.add_property ("scale-y", 0.8);
                    builder.add_property ("opacity", 0U);
                    yield builder.run ();

                    Utils.clear_window_cache (window);
                    break;

                case Meta.WindowType.MODAL_DIALOG:
                case Meta.WindowType.DIALOG:
                    actor.set_pivot_point (0.5f, 0.5f);

                    var builder = new TransitionBuilder (actor, 150, EASE_OUT_QUAD);
                    builder.add_property ("scale-x", 1.05);
                    builder.add_property ("scale-y", 1.05);
                    builder.add_property ("opacity", 0U);
                    yield builder.run ();
                    break;

                default:
                    if (NotificationStack.is_notification (window)) {
                        if (!(yield notification_stack.destroy_notification (actor)) && window.window_type == NOTIFICATION) {
                            /* This is a workaround for X11. On X11 notifications actually get the window type
                               notification which is according to mutter not allowed to have any destroy animations.
                               Therefore if the destroy animation didn't finish this means it was interrupted probably
                               because mutter destroyed the actor already so don't call destroy_completed
                               because that would lead to a use after free. */
                            destroying.remove (actor);
                            return;
                        }
                    }
                    break;
            }

            destroying.remove (actor);
            destroy_completed (actor);
        }

        /**
         * Cancel attached animation of an actor and reset its animation properties.
         */
        private void end_animation (ref Gee.HashSet<Meta.WindowActor> list, Meta.WindowActor actor) {
            if (!list.contains (actor)) {
                return;
            }

            cleanup_genie_effect (actor);
            actor.remove_all_transitions ();
            actor.opacity = 255U;
            actor.set_scale (1.0, 1.0);
            actor.translation_x = 0.0f;
            actor.translation_y = 0.0f;
            actor.rotation_angle_x = 0.0;
            actor.set_pivot_point (0.0f, 0.0f);

            list.remove (actor);
        }

        public override void kill_window_effects (Meta.WindowActor actor) {
            cleanup_genie_effect (actor);

            if (pending_size_change.unset (actor)) {
                size_change_completed (actor);
            }

            end_animation (ref emerging, actor);
            end_animation (ref unminimizing, actor);
            end_animation (ref minimizing, actor);
            end_animation (ref mapping, actor);
            end_animation (ref destroying, actor);
            end_animation (ref changing_size, actor);
            actor.translation_y = 0.0f;
            actor.set_scale (1.0, 1.0);
            actor.set_pivot_point (0.0f, 0.0f);
        }

        public override void switch_workspace (int from, int to, Meta.MotionDirection direction) {
            switch_workspace_completed ();
        }

        public override void kill_switch_workspace () {
            layout_manager.multitasking_view.kill_switch_workspace ();
        }

        public override void locate_pointer () {
            layout_manager.pointer_locator.show_ripple ();
        }

        public override bool keybinding_filter (Meta.KeyBinding binding) {
            if (!is_modal ()) {
                return false;
            }

            var action = Meta.Prefs.get_keybinding_action (binding.get_name ());

            switch (action) {
                case Meta.KeyBindingAction.OVERLAY_KEY:
                    if (behavior_settings.get_string ("overlay-action") == OPEN_MULTITASKING_VIEW) {
                        return filter_action (MULTITASKING_VIEW);
                    }

                    return true;
                case Meta.KeyBindingAction.WORKSPACE_1:
                case Meta.KeyBindingAction.WORKSPACE_2:
                case Meta.KeyBindingAction.WORKSPACE_3:
                case Meta.KeyBindingAction.WORKSPACE_4:
                case Meta.KeyBindingAction.WORKSPACE_5:
                case Meta.KeyBindingAction.WORKSPACE_6:
                case Meta.KeyBindingAction.WORKSPACE_7:
                case Meta.KeyBindingAction.WORKSPACE_8:
                case Meta.KeyBindingAction.WORKSPACE_9:
                case Meta.KeyBindingAction.WORKSPACE_10:
                case Meta.KeyBindingAction.WORKSPACE_11:
                case Meta.KeyBindingAction.WORKSPACE_12:
                case Meta.KeyBindingAction.WORKSPACE_LEFT:
                case Meta.KeyBindingAction.WORKSPACE_RIGHT:
                    return filter_action (SWITCH_WORKSPACE);
                case Meta.KeyBindingAction.SWITCH_APPLICATIONS:
                case Meta.KeyBindingAction.SWITCH_APPLICATIONS_BACKWARD:
                case Meta.KeyBindingAction.SWITCH_WINDOWS:
                case Meta.KeyBindingAction.SWITCH_WINDOWS_BACKWARD:
                case Meta.KeyBindingAction.SWITCH_GROUP:
                case Meta.KeyBindingAction.SWITCH_GROUP_BACKWARD:
                    return filter_action (SWITCH_WINDOWS);
                case Meta.KeyBindingAction.LOCATE_POINTER_KEY:
                    return filter_action (LOCATE_POINTER);
                case Meta.KeyBindingAction.NONE:
                    return filter_action (MEDIA_KEYS);
                default:
                    break;
            }

            switch (binding.get_name ()) {
                case "cycle-workspaces-next":
                case "cycle-workspaces-previous":
                case "switch-to-workspace-first":
                case "switch-to-workspace-last":
                    return filter_action (SWITCH_WORKSPACE);
                case "zoom-in":
                case "zoom-out":
                    return filter_action (ZOOM);
                case "toggle-multitasking-view":
                    return filter_action (MULTITASKING_VIEW);
                case "expose-all-windows":
                    return filter_action (WINDOW_OVERVIEW);
                case "screenshot":
                case "screenshot-clip":
                case "interactive-screenshot":
                    return filter_action (SCREENSHOT);
                case "area-screenshot":
                case "area-screenshot-clip":
                    return filter_action (SCREENSHOT_AREA);
                case "window-screenshot":
                case "window-screenshot-clip":
                    return filter_action (SCREENSHOT_WINDOW);
                default:
                    break;
            }

            return false;
        }

        public bool filter_action (ModalActions action) {
            if (!is_modal ()) {
                return false;
            }

            return modal_stack.peek_head ().filter_action (action);
        }

        public override void confirm_display_change () {
            unowned var monitor_manager = get_display ().get_context ().get_backend ().get_monitor_manager ();
            var timeout = monitor_manager.get_display_configuration_timeout ();
            var summary = ngettext (
                "Changes will automatically revert after %i second.",
                "Changes will automatically revert after %i seconds.",
                timeout
            );
            uint dialog_timeout_id = 0;

            var dialog = new AccessDialog (
                _("Keep new display settings?"),
                summary.printf (timeout),
                "preferences-desktop-display"
            ) {
                accept_label = _("Keep Settings"),
                deny_label = _("Use Previous Settings")
            };

            dialog.show.connect (() => {
                dialog_timeout_id = Timeout.add_seconds (timeout, () => {
                    dialog_timeout_id = 0;
                    dialog.close ();

                    return Source.REMOVE;
                });
            });

            dialog.response.connect ((res) => {
                if (dialog_timeout_id != 0) {
                    Source.remove (dialog_timeout_id);
                    dialog_timeout_id = 0;
                }

                complete_display_change (res == 0);
            });

            dialog.show ();
        }

        public override Meta.CloseDialog? create_close_dialog (Meta.Window window) {
            return new CloseDialog (window_tracker.get_app_for_window (window), window);
        }

        public override Meta.InhibitShortcutsDialog create_inhibit_shortcuts_dialog (Meta.Window window) {
            return new InhibitShortcutsDialog (window_tracker.get_app_for_window (window), window);
        }
    }
}
