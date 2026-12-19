/*
 * Copyright (C) 2026 Milo / Pantheon Plus
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace PantheonLauncher {

    public class DesktopLauncher : GLib.Object {
        public static bool launch (DesktopEntryRequest req) {
            if (req.path == null || req.path.strip ().length == 0) {
                warning ("DesktopLauncher: empty desktop file path");
                return false;
            }

            var app_info = new DesktopAppInfo.from_filename (req.path);
            if (app_info == null) {
                warning ("DesktopLauncher: failed to load %s", req.path);
                return false;
            }

            AppLaunchContext ctx;
            var display = Gdk.Display.get_default ();
            if (display != null) {
                ctx = display.get_app_launch_context ();
            } else {
                ctx = new AppLaunchContext ();
            }

            // Ensure launched apps do not inherit launcher-specific overrides
            ctx.unsetenv ("PANTHEON_LAUNCHER_DEBUG");

            if (req.gpu_preference == "NonDefault") {
                ctx.setenv ("DRI_PRIME", "1");
                ctx.setenv ("__NV_PRIME_RENDER_OFFLOAD", "1");
                ctx.setenv ("__GLX_VENDOR_LIBRARY_NAME", "nvidia");
            }

            try {
                if (req.action_name != null && req.action_name.strip ().length > 0) {
                    app_info.launch_action (req.action_name, ctx);
                } else {
                    app_info.launch (null, ctx);
                }
                return true;
            } catch (Error e) {
                warning ("DesktopLauncher: failed to launch %s: %s", req.path, e.message);
                return false;
            }
        }
    }
}
