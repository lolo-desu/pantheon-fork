/*
 * Copyright (C) 2026 Milo / Pantheon Plus
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace PantheonLauncher {

    public class LauncherService : GLib.Object {
        public signal void results_updated (GenericArray<SearchItem> items);
        public signal void close_requested ();
        public signal void fill_requested (string text);
        public signal void context_received (uint id, GenericArray<ContextOption> options);
        public signal void desktop_entry_requested (DesktopEntryRequest req);
        public signal void availability_changed (bool available, string? message);

        public bool available { get; private set; default = false; }
        public string? last_error { get; private set; default = null; }

        private Subprocess? proc = null;
        private OutputStream? stdin_stream = null;
        private DataInputStream? stdout_stream = null;
        private Cancellable? read_cancellable = null;

        private int max_results = 8;
        private bool shutting_down = false;
        private uint respawn_source_id = 0;
        private uint backoff_ms = 200;
        private string? pending_query = null;
        private bool debug_mode = false;

        public LauncherService (int max_results = 8) {
            this.max_results = max_results.clamp (1, 20);
            this.debug_mode = (Environment.get_variable ("PANTHEON_LAUNCHER_DEBUG") == "1");
        }

        public void start () {
            shutting_down = false;
            if (proc != null) {
                return;
            }
            spawn_process ();
        }

        public void set_max_results (int new_max) {
            int clamped = new_max.clamp (1, 20);
            if (clamped == max_results) {
                return;
            }
            max_results = clamped;
            if (proc != null) {
                restart ();
            }
        }

        public void restart () {
            stop_process (true);
            if (!shutting_down) {
                spawn_process ();
            }
        }

        public void shutdown () {
            shutting_down = true;
            cancel_respawn ();
            send_raw ("\"Exit\"");
            stop_process (false);
        }

        public void search (string query) {
            pending_query = query;
            if (proc == null) {
                if (!shutting_down && respawn_source_id == 0) {
                    spawn_process ();
                }
                if (proc == null) {
                    emit_unavailable_hint ();
                    return;
                }
            }

            var builder = new Json.Builder ();
            builder.begin_object ();
            builder.set_member_name ("Search");
            builder.add_string_value (query);
            builder.end_object ();

            var gen = new Json.Generator ();
            gen.set_root (builder.get_root ());
            string json = gen.to_data (null);
            send_raw (json);
        }

        public void activate (uint id) {
            send_raw ("{\"Activate\":%u}".printf (id));
        }

        public void activate_context (uint id, uint context_id) {
            send_raw ("{\"ActivateContext\":{\"id\":%u,\"context\":%u}}".printf (id, context_id));
        }

        public void complete (uint id) {
            send_raw ("{\"Complete\":%u}".printf (id));
        }

        public void request_context (uint id) {
            send_raw ("{\"Context\":%u}".printf (id));
        }

        public void request_contexts (uint[] ids) {
            if (ids.length == 0 || stdin_stream == null) {
                return;
            }
            var sb = new StringBuilder ();
            for (int i = 0; i < ids.length; i++) {
                sb.append_printf ("{\"Context\":%u}\n", ids[i]);
            }
            send_raw_block (sb.str);
        }

        public void quit_item (uint id) {
            send_raw ("{\"Quit\":%u}".printf (id));
        }

        public void interrupt () {
            send_raw ("\"Interrupt\"");
        }

        public void close_session () {
            pending_query = null;
            send_raw ("\"Close\"");
        }

        private string? resolve_binary () {
            if (FileUtils.test ("/usr/bin/pop-launcher", FileTest.IS_EXECUTABLE)) {
                return "/usr/bin/pop-launcher";
            }
            return Environment.find_program_in_path ("pop-launcher");
        }

        /*
         * libqalculate >= 5.13 prompts interactively on stdin ("Do you wish to activate
         * this option (default: no)?") when `calculate_as_you_type` is absent from
         * ~/.config/qalculate/qalc.cfg, swallowing the expression piped by pop-launcher's
         * calc plugin and producing "<expr> x = ?". Ensure non-interactive defaults exist
         * without overriding explicit user preferences.
         */
        private static void ensure_qalc_non_interactive () {
            string cfg_dir = Path.build_filename (Environment.get_user_config_dir (), "qalculate");
            string cfg_path = Path.build_filename (cfg_dir, "qalc.cfg");

            if (!FileUtils.test (cfg_path, FileTest.IS_REGULAR)) {
                DirUtils.create_with_parents (cfg_dir, 0700);
                string minimal = "[General]\nauto_update_exchange_rates=0\n\n[Mode]\ncalculate_as_you_type=0\n";
                try {
                    FileUtils.set_contents (cfg_path, minimal);
                } catch (Error e) {
                    warning ("Failed to seed %s: %s", cfg_path, e.message);
                }
                return;
            }

            string contents;
            try {
                FileUtils.get_contents (cfg_path, out contents);
            } catch (Error e) {
                return;
            }

            bool has_autocalc = false;
            bool has_mode_section = false;
            bool modified = false;

            string[] lines = contents.split ("\n");
            var out_lines = new GenericArray<string> ();
            foreach (unowned string raw_line in lines) {
                string trimmed = raw_line.strip ();
                if (!trimmed.has_prefix ("#") && !trimmed.has_prefix (";")) {
                    if (trimmed.has_prefix ("calculate_as_you_type=")) {
                        has_autocalc = true;
                    } else if (trimmed == "[Mode]") {
                        has_mode_section = true;
                    } else if (trimmed == "auto_update_exchange_rates=-1") {
                        out_lines.add ("auto_update_exchange_rates=0");
                        modified = true;
                        continue;
                    }
                }
                out_lines.add (raw_line);
            }

            if (!has_autocalc) {
                var rebuilt = new StringBuilder ();
                bool inserted = false;
                for (uint i = 0; i < out_lines.length; i++) {
                    unowned string line = out_lines[i];
                    rebuilt.append (line);
                    if (i + 1 < out_lines.length) {
                        rebuilt.append_c ('\n');
                    }
                    if (!inserted && has_mode_section && line.strip () == "[Mode]") {
                        rebuilt.append ("calculate_as_you_type=0\n");
                        inserted = true;
                    }
                }
                if (!inserted) {
                    if (rebuilt.len > 0 && rebuilt.str[rebuilt.len - 1] != '\n') {
                        rebuilt.append_c ('\n');
                    }
                    rebuilt.append ("\n[Mode]\ncalculate_as_you_type=0\n");
                }
                try {
                    FileUtils.set_contents (cfg_path, rebuilt.str);
                } catch (Error e) {
                    warning ("Failed to update %s: %s", cfg_path, e.message);
                }
                return;
            }

            if (modified) {
                var rebuilt = new StringBuilder ();
                for (uint i = 0; i < out_lines.length; i++) {
                    rebuilt.append (out_lines[i]);
                    if (i + 1 < out_lines.length) {
                        rebuilt.append_c ('\n');
                    }
                }
                try {
                    FileUtils.set_contents (cfg_path, rebuilt.str);
                } catch (Error e) {
                    warning ("Failed to update %s: %s", cfg_path, e.message);
                }
            }
        }

        private void spawn_process () {
            cancel_respawn ();
            ensure_qalc_non_interactive ();

            string? bin = resolve_binary ();
            if (bin == null) {
                available = false;
                last_error = I18n.tr (
                    "pop-launcher was not found (/usr/bin/pop-launcher)",
                    "未检测到 pop-launcher（/usr/bin/pop-launcher）"
                );
                availability_changed (false, last_error);
                emit_unavailable_hint ();
                return;
            }

            string max_str = max_results.to_string ();
            string[] argv = {
                bin,
                "--max-open", max_str,
                "--max-search", max_str,
                "--max-files", "100"
            };

            SubprocessFlags flags = SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE;
            if (!debug_mode) {
                flags |= SubprocessFlags.STDERR_SILENCE;
            }

            try {
                var launcher = new SubprocessLauncher (flags);
                proc = launcher.spawnv (argv);
                stdin_stream = proc.get_stdin_pipe ();
                stdout_stream = new DataInputStream (proc.get_stdout_pipe ());
                stdout_stream.set_newline_type (DataStreamNewlineType.LF);
                read_cancellable = new Cancellable ();

                available = true;
                last_error = null;
                availability_changed (true, null);

                start_read_loop ();

                if (pending_query != null) {
                    string q = pending_query;
                    search (q);
                }
            } catch (Error e) {
                proc = null;
                stdin_stream = null;
                stdout_stream = null;
                available = false;
                last_error = I18n.tr (
                    "Failed to start pop-launcher: %s",
                    "启动 pop-launcher 失败：%s"
                ).printf (e.message);
                warning ("%s", last_error);
                availability_changed (false, last_error);
                emit_unavailable_hint ();
                schedule_respawn ();
            }
        }

        private void stop_process (bool send_exit) {
            if (send_exit && stdin_stream != null) {
                send_raw ("\"Exit\"");
            }
            if (read_cancellable != null) {
                read_cancellable.cancel ();
                read_cancellable = null;
            }
            if (stdin_stream != null) {
                try {
                    stdin_stream.close (null);
                } catch (Error e) {
                    // Ignore
                }
                stdin_stream = null;
            }
            if (stdout_stream != null) {
                try {
                    stdout_stream.close (null);
                } catch (Error e) {
                    // Ignore
                }
                stdout_stream = null;
            }
            if (proc != null) {
                proc.force_exit ();
                proc = null;
            }
        }

        private void send_raw (string line) {
            if (stdin_stream == null) {
                return;
            }
            if (debug_mode) {
                debug ("pop-launcher >> %s", line);
            }
            send_raw_block (line + "\n");
        }

        private void send_raw_block (string payload) {
            if (stdin_stream == null) {
                return;
            }
            try {
                size_t written;
                stdin_stream.write_all (payload.data, out written, null);
                stdin_stream.flush (null);
            } catch (Error e) {
                if (debug_mode) {
                    warning ("pop-launcher write error: %s", e.message);
                }
                handle_process_exit ();
            }
        }

        private void start_read_loop () {
            var stream = stdout_stream;
            var cancellable = read_cancellable;
            if (stream == null || cancellable == null) {
                return;
            }

            stream.read_line_utf8_async.begin (Priority.DEFAULT, cancellable, (obj, res) => {
                if (cancellable.is_cancelled () || stream != stdout_stream) {
                    return;
                }

                try {
                    size_t len;
                    string? line = stream.read_line_utf8_async.end (res, out len);
                    if (line == null) {
                        handle_process_exit ();
                        return;
                    }

                    backoff_ms = 200;
                    string trimmed = line.strip ();
                    if (trimmed.length > 0) {
                        if (debug_mode) {
                            debug ("pop-launcher << %s", trimmed);
                        }
                        parse_response_line (trimmed);
                    }

                    start_read_loop ();
                } catch (Error e) {
                    if (e is IOError.CANCELLED || cancellable.is_cancelled ()) {
                        return;
                    }
                    if (debug_mode) {
                        warning ("pop-launcher read error: %s", e.message);
                    }
                    handle_process_exit ();
                }
            });
        }

        private void handle_process_exit () {
            stop_process (false);
            if (shutting_down) {
                return;
            }
            available = false;
            last_error = I18n.tr (
                "pop-launcher background process exited, restarting…",
                "pop-launcher 后台进程已退出，正在重新启动…"
            );
            availability_changed (false, last_error);
            schedule_respawn ();
        }

        private void cancel_respawn () {
            if (respawn_source_id != 0) {
                Source.remove (respawn_source_id);
                respawn_source_id = 0;
            }
        }

        private void schedule_respawn () {
            if (shutting_down || respawn_source_id != 0) {
                return;
            }
            uint delay = backoff_ms;
            backoff_ms = (backoff_ms * 2).clamp (200, 5000);
            respawn_source_id = Timeout.add (delay, () => {
                respawn_source_id = 0;
                if (!shutting_down && proc == null) {
                    spawn_process ();
                }
                return Source.REMOVE;
            });
        }

        private void emit_unavailable_hint () {
            var arr = new GenericArray<SearchItem> ();
            var hint = new SearchItem ();
            hint.id = 0;
            hint.name = I18n.tr (
                "Search backend pop-launcher is not ready",
                "搜索后端 pop-launcher 未就绪"
            );
            hint.description = last_error ?? I18n.tr (
                "Please verify /usr/bin/pop-launcher is installed",
                "请确认已安装 /usr/bin/pop-launcher"
            );
            hint.category_icon = new IconSource.from_name ("dialog-warning-symbolic");
            hint.is_notice = true;
            arr.add (hint);
            results_updated (arr);
        }

        private void parse_response_line (string line) {
            var parser = new Json.Parser ();
            try {
                parser.load_from_data (line, -1);
            } catch (Error e) {
                if (debug_mode) {
                    warning ("Failed to parse pop-launcher JSON: %s (%s)", e.message, line);
                }
                return;
            }

            unowned Json.Node? root = parser.get_root ();
            if (root == null) {
                return;
            }

            if (root.get_node_type () == Json.NodeType.VALUE) {
                string? val = root.get_string ();
                if (val == "Close") {
                    close_requested ();
                }
                return;
            }

            if (root.get_node_type () != Json.NodeType.OBJECT) {
                return;
            }

            unowned Json.Object obj = root.get_object ();

            if (obj.has_member ("Update")) {
                var items = new GenericArray<SearchItem> ();
                unowned Json.Node? update_node = obj.get_member ("Update");
                if (update_node != null && update_node.get_node_type () == Json.NodeType.ARRAY) {
                    unowned Json.Array arr = update_node.get_array ();
                    uint len = arr.get_length ();
                    for (uint i = 0; i < len; i++) {
                        unowned Json.Node elem = arr.get_element (i);
                        if (elem.get_node_type () != Json.NodeType.OBJECT) {
                            continue;
                        }
                        var parsed_item = parse_search_item (elem.get_object ());
                        I18n.localize_search_item (parsed_item);
                        items.add (parsed_item);
                    }
                }
                results_updated (items);
                return;
            }

            if (obj.has_member ("Fill")) {
                string? fill = obj.get_string_member ("Fill");
                if (fill != null) {
                    fill_requested (fill);
                }
                return;
            }

            if (obj.has_member ("Context")) {
                unowned Json.Object? ctx_obj = obj.get_object_member ("Context");
                if (ctx_obj != null) {
                    uint item_id = (uint) ctx_obj.get_int_member_with_default ("id", 0);
                    var options = new GenericArray<ContextOption> ();
                    if (ctx_obj.has_member ("options")) {
                        unowned Json.Array? opt_arr = ctx_obj.get_array_member ("options");
                        if (opt_arr != null) {
                            uint len = opt_arr.get_length ();
                            for (uint i = 0; i < len; i++) {
                                unowned Json.Object? o = opt_arr.get_object_element (i);
                                if (o == null) {
                                    continue;
                                }
                                uint oid = (uint) o.get_int_member_with_default ("id", 0);
                                string oname = o.get_string_member_with_default ("name", "");
                                if (oname.length > 0) {
                                    options.add (new ContextOption (oid, I18n.localize_context_option (oname)));
                                }
                            }
                        }
                    }
                    context_received (item_id, options);
                }
                return;
            }

            if (obj.has_member ("DesktopEntry")) {
                unowned Json.Object? de = obj.get_object_member ("DesktopEntry");
                if (de != null) {
                    var req = new DesktopEntryRequest ();
                    req.path = de.get_string_member_with_default ("path", "");
                    req.gpu_preference = de.get_string_member_with_default ("gpu_preference", "Default");
                    if (de.has_member ("action_name") && !de.get_null_member ("action_name")) {
                        req.action_name = de.get_string_member ("action_name");
                    } else {
                        req.action_name = null;
                    }
                    desktop_entry_requested (req);
                }
                return;
            }
        }

        private static SearchItem parse_search_item (Json.Object obj) {
            var item = new SearchItem ();
            item.id = (uint) obj.get_int_member_with_default ("id", 0);
            item.name = obj.get_string_member_with_default ("name", "");
            if (obj.has_member ("description") && !obj.get_null_member ("description")) {
                item.description = obj.get_string_member_with_default ("description", "");
            }
            if (obj.has_member ("icon") && !obj.get_null_member ("icon")) {
                item.icon = parse_icon_source (obj.get_member ("icon"));
            }
            if (obj.has_member ("category_icon") && !obj.get_null_member ("category_icon")) {
                item.category_icon = parse_icon_source (obj.get_member ("category_icon"));
            }
            if (obj.has_member ("window") && !obj.get_null_member ("window")) {
                item.is_window = true;
                unowned Json.Node? win_node = obj.get_member ("window");
                if (win_node != null && win_node.get_node_type () == Json.NodeType.ARRAY) {
                    unowned Json.Array win_arr = win_node.get_array ();
                    if (win_arr.get_length () >= 2) {
                        item.window_gen = (uint32) win_arr.get_int_element (0);
                        item.window_id = (uint32) win_arr.get_int_element (1);
                    }
                }
            }
            return item;
        }

        private static IconSource? parse_icon_source (Json.Node node) {
            if (node.get_node_type () != Json.NodeType.OBJECT) {
                return null;
            }
            unowned Json.Object obj = node.get_object ();
            if (obj.has_member ("Name") && !obj.get_null_member ("Name")) {
                string name = obj.get_string_member_with_default ("Name", "");
                if (name.length > 0) {
                    return new IconSource.from_name (name);
                }
            }
            if (obj.has_member ("Mime") && !obj.get_null_member ("Mime")) {
                string mime = obj.get_string_member_with_default ("Mime", "");
                if (mime.length > 0) {
                    return new IconSource.from_mime (mime);
                }
            }
            return null;
        }
    }
}
