/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Configuration loader and live FileMonitor hot-reloader for gala-rounded-corners.
 * Optional config file: ~/.config/gala-rounded-corners.conf
 *
 * Example:
 *   enabled=true
 *   radius=10
 *   keep_csd_shadows=true
 *   round_in_overview=true
 *   border_alpha=auto    # or 0.0 .. 1.0 (auto = 0.45 dark / 0.18 light)
 *   debug=false
 *   exclude=com.example.App,another-wm-class
 */

namespace GalaRoundedCorners {

    public class Config : GLib.Object {
        public const float DEFAULT_RADIUS = 10.0f;
        public const float BORDER_ALPHA_AUTO = -1.0f;
        public const float DEFAULT_DARK_BORDER_ALPHA = 0.45f;
        public const float DEFAULT_LIGHT_BORDER_ALPHA = 0.18f;
        public const float DEFAULT_DARK_HILITE_ALPHA = 0.06f;

        public bool enabled { get; private set; default = true; }
        public float radius { get; private set; default = DEFAULT_RADIUS; }
        public bool keep_csd_shadows { get; private set; default = true; }
        public bool round_in_overview { get; private set; default = true; }
        public float border_alpha { get; private set; default = BORDER_ALPHA_AUTO; }
        public bool debug_logging { get; private set; default = false; }

        public signal void changed ();

        private GenericSet<string> excluded_classes;
        private string config_path;
        private FileMonitor? monitor = null;

        private const string[] BUILTIN_EXCLUDES = {
            "gala",
            "wingpanel",
            "plank",
            "io.elementary.dock",
            "io.pantheon.snip",
            "io.pantheon.snip.pin",
            "pantheon-snip",
            "io.elementary.pantheon.launcher",
            "pantheon-launcher",
            "io.elementary.pantheon.clip",
            "pantheon-clip"
        };

        public Config () {
            excluded_classes = new GenericSet<string> (str_hash, str_equal);
            reset_defaults ();

            config_path = PantheonPlus.SettingsConf.config_path ("gala-rounded-corners.conf");
            load ();
            start_monitor ();
        }

        public void stop () {
            if (monitor != null) {
                monitor.cancel ();
                monitor = null;
            }
        }

        public bool is_excluded (string? wm_class, string? wm_instance, string? gtk_app_id) {
            if (wm_class != null && wm_class.length > 0 && excluded_classes.contains (wm_class.down ())) {
                return true;
            }
            if (wm_instance != null && wm_instance.length > 0 && excluded_classes.contains (wm_instance.down ())) {
                return true;
            }
            if (gtk_app_id != null && gtk_app_id.length > 0 && excluded_classes.contains (gtk_app_id.down ())) {
                return true;
            }
            return false;
        }

        public float resolve_border_alpha (bool dark_mode) {
            if (border_alpha >= 0.0f) {
                return border_alpha;
            }
            return dark_mode ? DEFAULT_DARK_BORDER_ALPHA : DEFAULT_LIGHT_BORDER_ALPHA;
        }

        public float resolve_hilite_alpha (bool dark_mode) {
            // Explicit border_alpha=0 disables perimeter chrome completely
            if (border_alpha >= 0.0f && border_alpha <= 0.001f) {
                return 0.0f;
            }
            return dark_mode ? DEFAULT_DARK_HILITE_ALPHA : 0.0f;
        }

        private void reset_defaults () {
            enabled = true;
            radius = DEFAULT_RADIUS;
            keep_csd_shadows = true;
            round_in_overview = true;
            border_alpha = BORDER_ALPHA_AUTO;
            debug_logging = false;
            excluded_classes.remove_all ();
            foreach (unowned string name in BUILTIN_EXCLUDES) {
                excluded_classes.add (name);
            }
        }

        public void load () {
            reset_defaults ();
            var entries = PantheonPlus.SettingsConf.read_file (config_path, true);
            entries.foreach ((key, val) => {
                switch (key) {
                    case "enabled":
                        enabled = PantheonPlus.SettingsConf.parse_bool (val, true);
                        break;
                    case "radius":
                        double r = 0.0;
                        if (double.try_parse (val, out r) && r >= 0.0 && r <= 48.0) {
                            radius = (float) r;
                        }
                        break;
                    case "keep_csd_shadows":
                        keep_csd_shadows = PantheonPlus.SettingsConf.parse_bool (val, true);
                        break;
                    case "round_in_overview":
                        round_in_overview = PantheonPlus.SettingsConf.parse_bool (val, true);
                        break;
                    case "border_alpha":
                        if (val.down () == "auto") {
                            border_alpha = BORDER_ALPHA_AUTO;
                        } else {
                            double ba = 0.0;
                            if (double.try_parse (val, out ba) && ba >= 0.0 && ba <= 1.0) {
                                border_alpha = (float) ba;
                            }
                        }
                        break;
                    case "debug":
                        debug_logging = PantheonPlus.SettingsConf.parse_bool (val, false);
                        break;
                    case "exclude":
                        foreach (string item in val.split (",")) {
                            string cleaned = item.strip ().down ();
                            if (cleaned.length > 0) {
                                excluded_classes.add (cleaned);
                            }
                        }
                        break;
                    default:
                        break;
                }
            });
        }

        private void start_monitor () {
            monitor = PantheonPlus.SettingsConf.watch_file (config_path, () => {
                load ();
                changed ();
            }, 150);
        }
    }
}
