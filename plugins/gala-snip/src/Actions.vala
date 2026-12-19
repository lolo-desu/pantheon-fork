/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Output actions for gala-snip: native Mutter clipboard (with wl-copy fallback),
 * XDG Pictures PNG save, pantheon-pin launch, Satty annotation launch, and notify-send.
 */

namespace GalaSnip {

    public class Actions {

        /**
         * Copy PNG bytes to Wayland + XWayland clipboard instantaneously via Mutter's
         * native Meta.SelectionSourceMemory (0 fork overhead, feeds pantheon-clip-daemon
         * via Mutter's native XWayland clipboard bridge), with wl-copy fallback.
         */
        public static void copy_png_to_clipboard (Gala.WindowManager wm, uint8[] png_bytes) {
            if (copy_via_meta_selection (wm, "image/png", png_bytes)) {
                return;
            }
            copy_via_wl_copy_async ("image/png", png_bytes);
        }

        public static void copy_text_to_clipboard (Gala.WindowManager wm, string text) {
            uint8[] bytes = new uint8[text.length];
            Memory.copy (bytes, text.data, text.length);
            if (copy_via_meta_selection (wm, "text/plain;charset=utf-8", bytes)) {
                return;
            }
            copy_via_wl_copy_async ("text/plain;charset=utf-8", bytes);
        }

        private static bool copy_via_meta_selection (Gala.WindowManager wm, string mime, uint8[] data) {
            try {
                var bytes = new Bytes (data);
                var source = new Meta.SelectionSourceMemory (mime, bytes);
                wm.get_display ().get_selection ().set_owner (Meta.SelectionType.SELECTION_CLIPBOARD, source);
                return true;
            } catch (GLib.Error e) {
                warning ("gala-snip: Meta.SelectionSourceMemory failed for %s: %s", mime, e.message);
                return false;
            }
        }

        private static void copy_via_wl_copy_async (string mime, uint8[] data) {
            try {
                var launcher = new SubprocessLauncher (SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE);
                string? wl_display = Environment.get_variable ("WAYLAND_DISPLAY");
                string[] argv;
                if (wl_display != null && wl_display.length > 0) {
                    argv = { "wl-copy", "--type", mime };
                } else {
                    argv = { "xclip", "-selection", "clipboard", "-t", mime };
                }
                var proc = launcher.spawnv (argv);
                var stdin_stream = proc.get_stdin_pipe ();
                if (stdin_stream != null) {
                    var bytes = new Bytes (data);
                    stdin_stream.write_bytes_async.begin (bytes, Priority.DEFAULT, null, (obj, res) => {
                        try {
                            stdin_stream.write_bytes_async.end (res);
                            stdin_stream.close_async.begin (Priority.DEFAULT, null);
                        } catch (GLib.Error e) {
                            warning ("gala-snip: clipboard helper stdin write failed: %s", e.message);
                        }
                    });
                }
            } catch (GLib.Error e) {
                warning ("gala-snip: clipboard helper fallback spawn failed: %s", e.message);
            }
        }

        /**
         * Resolve screenshot save directory:
         * 1. Optional `screenshot_dir=...` from <XDG_CONFIG_HOME>/pantheon-plus/settings.conf
         * 2. <XDG_PICTURES_DIR>/Screenshots (or <XDG_PICTURES_DIR>/截图 when XDG Pictures ends with 图片)
         * 3. Fallback to ~/Pictures/Screenshots
         */
        private static string resolve_screenshot_dir () {
            string home = Environment.get_home_dir ();
            string conf_path = PantheonPlus.SettingsConf.config_path (
                Path.build_filename ("pantheon-plus", "settings.conf")
            );
            string? val = PantheonPlus.SettingsConf.get_string (conf_path, "screenshot_dir");
            if (val != null && val.length > 0) {
                if (val == "~") {
                    return home;
                } else if (val.has_prefix ("~/")) {
                    return Path.build_filename (home, val.substring (2));
                }
                return val;
            }

            string? pic_dir = Environment.get_user_special_dir (UserDirectory.PICTURES);
            if (pic_dir != null && pic_dir.length > 0 && pic_dir != home) {
                if (pic_dir.has_suffix ("图片")) {
                    return Path.build_filename (pic_dir, "截图");
                }
                return Path.build_filename (pic_dir, "Screenshots");
            }

            return Path.build_filename (home, "Pictures", "Screenshots");
        }

        /**
         * Resolve screenshot save directory (settings.conf screenshot_dir or <XDG_PICTURES_DIR>/Screenshots)
         * and save Screenshot_YYYYMMDD_HHMMSS.png.
         */
        public static string? save_png_to_pictures (uint8[] png_bytes) {
            string out_dir = resolve_screenshot_dir ();
            if (DirUtils.create_with_parents (out_dir, 0755) != 0) {
                warning ("gala-snip: failed to create screenshot dir %s", out_dir);
                return null;
            }

            var now = new DateTime.now_local ();
            string ts = now.format ("%Y%m%d_%H%M%S");
            string out_path = Path.build_filename (out_dir, "Screenshot_%s.png".printf (ts));

            for (int suffix = 1; FileUtils.test (out_path, FileTest.EXISTS) && suffix < 100; suffix++) {
                out_path = Path.build_filename (out_dir, "Screenshot_%s_%d.png".printf (ts, suffix));
            }

            try {
                FileUtils.set_data (out_path, png_bytes);
                return out_path;
            } catch (FileError e) {
                warning ("gala-snip: failed to save screenshot to %s: %s", out_path, e.message);
                return null;
            }
        }

        private static string? write_temp_png (string tmpl, uint8[] png_bytes) {
            try {
                string tmp_path;
                int fd = FileUtils.open_tmp (tmpl, out tmp_path);
                if (fd >= 0) {
                    Posix.close (fd);
                }
                FileUtils.set_data (tmp_path, png_bytes);
                return tmp_path;
            } catch (FileError e) {
                warning ("gala-snip: failed to write temp PNG (%s): %s", tmpl, e.message);
                return null;
            }
        }

        public static void launch_pin (uint8[] png_bytes, int logical_w, int logical_h) {
            string? tmp_path = write_temp_png ("pantheon-snip-pin-XXXXXX.png", png_bytes);
            if (tmp_path == null) {
                return;
            }

            string pin_bin = Path.build_filename (Environment.get_home_dir (), ".local", "bin", "pantheon-pin");
            if (!FileUtils.test (pin_bin, FileTest.IS_EXECUTABLE)) {
                string? found = Environment.find_program_in_path ("pantheon-pin");
                if (found != null) {
                    pin_bin = found;
                }
            }

            string[] argv = {
                pin_bin,
                tmp_path,
                "--logical-width", logical_w.to_string (),
                "--logical-height", logical_h.to_string (),
                "--delete-on-exit"
            };

            spawn_detached (argv);
        }

        public static void launch_satty (uint8[] png_bytes) {
            string? tmp_path = write_temp_png ("pantheon-snip-edit-XXXXXX.png", png_bytes);
            if (tmp_path == null) {
                return;
            }

            string[] argv = {
                "sh", "-c", "satty -f \"$1\"; rm -f \"$1\"", "_", tmp_path
            };
            spawn_detached (argv);
        }

        public static void notify (string title, string body) {
            string[] argv = {
                "notify-send",
                "-a", "Pantheon Snip",
                "-i", "applets-screenshooter",
                title,
                body
            };
            spawn_detached (argv);
        }

        private static void spawn_detached (string[] argv) {
            try {
                Process.spawn_async (
                    null,
                    argv,
                    null,
                    SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                    null,
                    null
                );
            } catch (SpawnError e) {
                warning ("gala-snip: failed to spawn %s: %s", argv.length > 0 ? argv[0] : "(empty)", e.message);
            }
        }
    }
}
