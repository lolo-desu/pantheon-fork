/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Z-ordered visible window rectangle snapshot for Snipaste-style smart hover detection.
 */

namespace GalaSnip {

    public struct DetectedRect {
        public double x1;
        public double y1;
        public double x2;
        public double y2;
        public bool is_monitor;

        public double width () {
            return Math.fmax (0.0, x2 - x1);
        }

        public double height () {
            return Math.fmax (0.0, y2 - y1);
        }

        public bool contains (double x, double y) {
            return x >= x1 && x <= x2 && y >= y1 && y <= y2;
        }
    }

    public class WindowDetector : GLib.Object {
        private GenericArray<DetectedRect?> rects;

        public WindowDetector () {
            rects = new GenericArray<DetectedRect?> ();
        }

        /**
         * Snapshot all visible normal/dialog/utility windows on the active workspace
         * in strict topmost-first stacking order, followed by full monitor rectangles
         * as fallback targets when hovering empty desktop wallpaper.
         */
        public void snapshot (Gala.WindowManager wm, CaptureManager capture) {
            rects.remove_range (0, rects.length);

            unowned Meta.Display display = wm.get_display ();
            unowned Meta.WorkspaceManager ws_mgr = display.get_workspace_manager ();
            unowned Meta.Workspace? active_ws = ws_mgr.get_active_workspace ();

            var all_windows = display.list_all_windows ();
            var input_slist = new GLib.SList<Meta.Window> ();
            foreach (unowned Meta.Window w in all_windows) {
                if (is_selectable_window (wm, w, active_ws)) {
                    input_slist.prepend (w);
                }
            }

            // sort_windows_by_stacking returns bottom-to-top; reverse for topmost-first.
            var sorted = display.sort_windows_by_stacking (input_slist);
            sorted.reverse ();

            int st_x1 = capture.stage_x;
            int st_y1 = capture.stage_y;
            int st_x2 = capture.stage_x + capture.stage_w;
            int st_y2 = capture.stage_y + capture.stage_h;

            foreach (unowned Meta.Window w in sorted) {
                Mtk.Rectangle fr = w.get_frame_rect ();
                if (fr.width < 16 || fr.height < 16) {
                    continue;
                }

                // Clamp window rect to visible stage bounds (handles off-edge windows cleanly)
                int cx1 = fr.x.clamp (st_x1, st_x2);
                int cy1 = fr.y.clamp (st_y1, st_y2);
                int cx2 = (fr.x + fr.width).clamp (st_x1, st_x2);
                int cy2 = (fr.y + fr.height).clamp (st_y1, st_y2);

                if (cx2 - cx1 < 16 || cy2 - cy1 < 16) {
                    continue;
                }

                DetectedRect r = {
                    (double) cx1,
                    (double) cy1,
                    (double) cx2,
                    (double) cy2,
                    false
                };
                rects.add (r);
            }

            // Fallback: full monitor bounds (just like Snipaste when hovering desktop)
            for (int i = 0; i < capture.monitors.length; i++) {
                unowned MonitorCapture m = capture.monitors[i];
                DetectedRect mr = {
                    (double) m.geom.x,
                    (double) m.geom.y,
                    (double) (m.geom.x + m.geom.width),
                    (double) (m.geom.y + m.geom.height),
                    true
                };
                rects.add (mr);
            }
        }

        private static bool is_shell_chrome_id (string? raw) {
            if (raw == null || raw.length == 0) {
                return false;
            }
            string id = raw.strip ().down ();
            return id == "io.elementary.wingpanel" ||
                   id == "wingpanel" ||
                   id == "io.elementary.dock" ||
                   id == "plank" ||
                   id == "io.elementary.notifications" ||
                   id == "io.elementary.pantheon.launcher" ||
                   id == "pantheon-launcher" ||
                   id == "io.elementary.pantheon.clip" ||
                   id == "pantheon-clip";
        }

        private static bool is_selectable_window (Gala.WindowManager wm, Meta.Window w, Meta.Workspace? active_ws) {
            if (w.minimized) {
                return false;
            }
            if (!w.showing_on_its_workspace ()) {
                return false;
            }
            if (w.is_override_redirect ()) {
                return false;
            }
            if (active_ws != null && !w.is_on_all_workspaces () && !w.located_on_workspace (active_ws)) {
                return false;
            }

            // On Pantheon 8 Wayland, Wingpanel/Dock/Notifications are xdg_toplevel surfaces
            // with Meta.WindowType.NORMAL moved out of wm.window_group into Gala's shell_group
            // (and auto-hidden Dock keeps showing_on_its_workspace()==true with actor.visible==false).
            unowned Clutter.Actor? actor = w.get_compositor_private () as Clutter.Actor;
            if (actor == null || !actor.visible || actor.opacity == 0) {
                return false;
            }
            unowned Clutter.Actor? parent = actor.get_parent ();
            if (parent != wm.window_group && parent != wm.top_window_group) {
                return false;
            }

            if (is_shell_chrome_id (w.get_gtk_application_id ()) ||
                is_shell_chrome_id (w.get_wm_class ()) ||
                is_shell_chrome_id (w.get_wm_class_instance ())) {
                return false;
            }

            switch (w.get_window_type ()) {
                case Meta.WindowType.DESKTOP:
                case Meta.WindowType.DOCK:
                case Meta.WindowType.OVERRIDE_OTHER:
                case Meta.WindowType.SPLASHSCREEN:
                case Meta.WindowType.TOOLTIP:
                case Meta.WindowType.DND:
                case Meta.WindowType.NOTIFICATION:
                    return false;
                default:
                    return true;
            }
        }

        public bool hit_test (double sx, double sy, out DetectedRect result) {
            for (int i = 0; i < rects.length; i++) {
                var r = rects[i];
                if (r != null && r.contains (sx, sy)) {
                    result = r;
                    return true;
                }
            }
            result = { 0.0, 0.0, 0.0, 0.0, false };
            return false;
        }

        public void clear () {
            rects.remove_range (0, rects.length);
        }
    }
}
