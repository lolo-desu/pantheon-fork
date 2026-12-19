/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Gala 8.6.2 (Mutter 51) GPU shader plugin enforcing uniform rounded corners
 * across all normal/dialog/utility windows without clipping CSD drop shadows
 * or blocking fullscreen Direct Scanout.
 */

namespace GalaRoundedCorners {

    public class Plugin : Gala.Plugin {
        private Config? config = null;
        private WindowTracker? tracker = null;
        private ulong style_notify_id = 0;

        public override void initialize (Gala.WindowManager wm) {
            unowned string? session_type = Environment.get_variable ("GALA_SESSION_TYPE");
            if (session_type == "greeter" || session_type == "installer") {
                message ("gala-rounded-corners: skipping initialization in %s session", session_type);
                return;
            }

            config = new Config ();
            tracker = new WindowTracker (wm, config);

            unowned var style_mgr = Gala.Drawing.StyleManager.get_instance ();
            tracker.dark_mode = (style_mgr.prefers_color_scheme == Gala.Drawing.StyleManager.ColorScheme.DARK);
            style_notify_id = style_mgr.notify["prefers-color-scheme"].connect (() => {
                if (tracker != null) {
                    tracker.dark_mode = (style_mgr.prefers_color_scheme == Gala.Drawing.StyleManager.ColorScheme.DARK);
                    tracker.sync_all ();
                }
            });

            message ("gala-rounded-corners: initialized (radius=%.1fpx, keep_csd_shadows=%s, round_in_overview=%s, border_alpha=%.2f, hilite_alpha=%.2f, debug=%s)",
                config.radius,
                config.keep_csd_shadows ? "true" : "false",
                config.round_in_overview ? "true" : "false",
                config.resolve_border_alpha (tracker.dark_mode),
                config.resolve_hilite_alpha (tracker.dark_mode),
                config.debug_logging ? "true" : "false");
        }

        public override void destroy () {
            if (style_notify_id != 0) {
                unowned var style_mgr = Gala.Drawing.StyleManager.get_instance ();
                if (SignalHandler.is_connected (style_mgr, style_notify_id)) {
                    style_mgr.disconnect (style_notify_id);
                }
                style_notify_id = 0;
            }
            if (tracker != null) {
                tracker.destroy ();
                tracker = null;
            }
            if (config != null) {
                config.stop ();
                config = null;
            }
        }
    }
}

public Gala.PluginInfo register_plugin () {
    return Gala.PluginInfo () {
        name = "Rounded Corners",
        author = "Milo / Pantheon Tools",
        plugin_type = typeof (GalaRoundedCorners.Plugin),
        provides = Gala.PluginFunction.ADDITION,
        load_priority = Gala.LoadPriority.DEFERRED
    };
}
