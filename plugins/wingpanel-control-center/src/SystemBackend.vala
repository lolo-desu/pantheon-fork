/*
 * SystemBackend.vala — Pure asynchronous system, MPRIS (deduplicated by unique bus owner),
 * dark mode, night light, DND, backlight, Caffeine (--minutes), and session/utility backend.
 * Zero synchronous subprocesses on GTK4; maintains GTK3 compatibility under WINGPANEL_GTK3.
 * SPDX-License-Identifier: MIT
 */

namespace PantheonControlCenter {

    public struct MediaState {
        public bool active;
        public bool playing;
        public string bus_name;
        public string owner;
        public string title;
        public string artist;
        public string art_url;
        public string desktop_entry;
        public string identity;
    }

    public class SystemBackend : Object {
        public bool control_center_enabled { get; private set; default = false; }

        public bool dnd_enabled { get; private set; default = false; }
        public bool dark_mode { get; private set; default = false; }
        public bool night_light { get; private set; default = false; }

        public bool caffeine_active { get; private set; default = false; }
        public int caffeine_duration_minutes { get; private set; default = 0; }
        public string caffeine_mode { get; private set; default = "idle-sleep"; }
        public int caffeine_remaining_seconds { get; private set; default = -1; }

        public bool has_brightness { get; private set; default = false; }
        public double brightness { get; private set; default = 0.8; }

        public MediaState media;
        public GLib.Icon? media_app_icon { get; private set; default = null; }

#if WINGPANEL_GTK3
        public bool wifi_enabled { get; private set; default = false; }
        public string wifi_ssid { get; private set; default = "未连接"; }
        public bool bt_enabled { get; private set; default = false; }
        public double volume { get; private set; default = 0.5; }
        public bool muted { get; private set; default = false; }
#endif

        public signal void config_changed ();
        public signal void state_updated ();
        public signal void media_updated ();
        public signal void caffeine_updated ();

        private class MprisEntry : Object {
            public string owner = "";
            public string bus_name = "";
            public bool playing = false;
            public string title = "";
            public string artist = "";
            public string art_url = "";
            public string desktop_entry = "";
            public string identity = "";
            public int64 updated_us = 0;
        }

        private FileMonitor? config_monitor = null;
        private FileMonitor? caffeine_state_monitor = null;
        private string config_path = "";

        private GLib.Settings? gnome_iface_settings = null;
        private GLib.Settings? elem_iface_settings = null;
        private GLib.Settings? elem_prefers_settings = null;
        private GLib.Settings? color_settings = null;
        private GLib.Settings? notif_settings = null;

        private DBusConnection? session_bus = null;
        private DBusConnection? system_bus = null;
        private uint accounts_sub_id = 0;
        private uint mpris_owner_sub_id = 0;
        private uint mpris_props_sub_id = 0;
        private uint caffeine_countdown_id = 0;

        private string backlight_dir = "";
        private int backlight_max = 0;
        private bool caffeine_query_in_flight = false;
        private bool disposed = false;

        // owner -> MprisEntry (guarantees 1 entry per process/unique bus owner)
        private HashTable<string, MprisEntry> mpris_by_owner;
        // well-known bus_name -> owner
        private HashTable<string, string> mpris_name_to_owner;

        public SystemBackend () {
            media = MediaState () {
                active = false,
                playing = false,
                bus_name = "",
                owner = "",
                title = "",
                artist = "",
                art_url = "",
                desktop_entry = "",
                identity = ""
            };

            mpris_by_owner = new HashTable<string, MprisEntry> (str_hash, str_equal);
            mpris_name_to_owner = new HashTable<string, string> (str_hash, str_equal);

            init_settings ();
            detect_sysfs_backlight ();
            setup_config_watch ();
            setup_caffeine_state_watch ();
            reload_config ();
            init_dbus_async.begin ();
            refresh_caffeine_async.begin ();
        }

        public override void dispose () {
            disposed = true;
            if (caffeine_countdown_id != 0) {
                Source.remove (caffeine_countdown_id);
                caffeine_countdown_id = 0;
            }
            if (session_bus != null) {
                if (mpris_owner_sub_id != 0) {
                    session_bus.signal_unsubscribe (mpris_owner_sub_id);
                    mpris_owner_sub_id = 0;
                }
                if (mpris_props_sub_id != 0) {
                    session_bus.signal_unsubscribe (mpris_props_sub_id);
                    mpris_props_sub_id = 0;
                }
            }
            if (system_bus != null && accounts_sub_id != 0) {
                system_bus.signal_unsubscribe (accounts_sub_id);
                accounts_sub_id = 0;
            }
            base.dispose ();
        }

        private void init_settings () {
            unowned var src = SettingsSchemaSource.get_default ();
            if (src == null) {
                return;
            }

            var s_gnome = src.lookup ("org.gnome.desktop.interface", true);
            if (s_gnome != null && s_gnome.has_key ("color-scheme")) {
                gnome_iface_settings = new GLib.Settings ("org.gnome.desktop.interface");
                gnome_iface_settings.changed["color-scheme"].connect (() => {
                    sync_dark_mode_from_settings (gnome_iface_settings.get_string ("color-scheme"));
                });
                dark_mode = (gnome_iface_settings.get_string ("color-scheme").down () == "prefer-dark");
            }

            var s_elem_iface = src.lookup ("io.elementary.desktop.interface", true);
            if (s_elem_iface != null && s_elem_iface.has_key ("color-scheme")) {
                elem_iface_settings = new GLib.Settings ("io.elementary.desktop.interface");
                elem_iface_settings.changed["color-scheme"].connect (() => {
                    sync_dark_mode_from_settings (elem_iface_settings.get_string ("color-scheme"));
                });
                if (!dark_mode) {
                    dark_mode = (elem_iface_settings.get_string ("color-scheme").down () == "prefer-dark");
                }
            }

            var s_elem_pref = src.lookup ("io.elementary.settings-daemon.prefers-color-scheme", true);
            if (s_elem_pref != null && s_elem_pref.has_key ("color-scheme")) {
                elem_prefers_settings = new GLib.Settings ("io.elementary.settings-daemon.prefers-color-scheme");
                elem_prefers_settings.changed["color-scheme"].connect (() => {
                    sync_dark_mode_from_settings (elem_prefers_settings.get_string ("color-scheme"));
                });
                if (!dark_mode) {
                    dark_mode = (elem_prefers_settings.get_string ("color-scheme").down () == "prefer-dark");
                }
            }

            var s_col = src.lookup ("org.gnome.settings-daemon.plugins.color", true);
            if (s_col != null && s_col.has_key ("night-light-enabled")) {
                color_settings = new GLib.Settings ("org.gnome.settings-daemon.plugins.color");
                color_settings.changed["night-light-enabled"].connect (() => {
                    night_light = color_settings.get_boolean ("night-light-enabled");
                    state_updated ();
                });
                night_light = color_settings.get_boolean ("night-light-enabled");
            }

            var s_notif = src.lookup ("io.elementary.notifications", true);
            if (s_notif != null && s_notif.has_key ("do-not-disturb")) {
                notif_settings = new GLib.Settings ("io.elementary.notifications");
                notif_settings.changed["do-not-disturb"].connect (() => {
                    dnd_enabled = notif_settings.get_boolean ("do-not-disturb");
                    state_updated ();
                });
                dnd_enabled = notif_settings.get_boolean ("do-not-disturb");
            }
        }

        private void sync_dark_mode_from_settings (string scheme) {
            bool is_dark = (scheme.down () == "prefer-dark");
            if (is_dark != dark_mode) {
                dark_mode = is_dark;
                state_updated ();
            }
        }

        private void detect_sysfs_backlight () {
            try {
                var dir = Dir.open ("/sys/class/backlight", 0);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    string base_dir = Path.build_filename ("/sys/class/backlight", name);
                    string max_path = Path.build_filename (base_dir, "max_brightness");
                    string cur_path = Path.build_filename (base_dir, "brightness");
                    if (FileUtils.test (max_path, FileTest.IS_REGULAR) &&
                        FileUtils.test (cur_path, FileTest.IS_REGULAR)) {
                        string max_s = "";
                        if (FileUtils.get_contents (max_path, out max_s)) {
                            int mv = int.parse (max_s.strip ());
                            if (mv > 0) {
                                backlight_dir = base_dir;
                                backlight_max = mv;
                                has_brightness = true;
                                read_sysfs_brightness ();
                                break;
                            }
                        }
                    }
                }
            } catch (Error e) {
                has_brightness = false;
            }
        }

        private void read_sysfs_brightness () {
            if (backlight_dir.length == 0 || backlight_max <= 0) {
                return;
            }
            try {
                string cur_s = "";
                if (FileUtils.get_contents (Path.build_filename (backlight_dir, "brightness"), out cur_s)) {
                    double v = (double) int.parse (cur_s.strip ()) / (double) backlight_max;
                    brightness = v.clamp (0.05, 1.0);
                }
            } catch (Error e) {
                // ignore
            }
        }

        private async void init_dbus_async () {
            // Session bus: MPRIS + gsd-power brightness
            try {
                session_bus = yield Bus.get (BusType.SESSION, null);
                if (!disposed && session_bus != null) {
                    setup_mpris_watches ();
                    discover_mpris_players_async.begin ();
                    if (!has_brightness) {
                        probe_gsd_brightness_async.begin ();
                    }
                }
            } catch (Error e) {
                warning ("wingpanel-control-center: session bus failed: %s", e.message);
            }

            // System bus: AccountsService PrefersColorScheme
            try {
                system_bus = yield Bus.get (BusType.SYSTEM, null);
                if (!disposed && system_bus != null) {
                    string user_path = "/org/freedesktop/Accounts/User%u".printf ((uint) Posix.getuid ());
                    accounts_sub_id = system_bus.signal_subscribe (
                        "org.freedesktop.Accounts",
                        "org.freedesktop.DBus.Properties",
                        "PropertiesChanged",
                        user_path,
                        "io.elementary.pantheon.AccountsService",
                        DBusSignalFlags.NONE,
                        (conn, sender, path, iface, sig, parameters) => {
                            query_accounts_color_scheme_async.begin ();
                        }
                    );
                    query_accounts_color_scheme_async.begin ();
                }
            } catch (Error e) {
                // ignore
            }
        }

        private async void query_accounts_color_scheme_async () {
            if (system_bus == null || disposed) {
                return;
            }
            string user_path = "/org/freedesktop/Accounts/User%u".printf ((uint) Posix.getuid ());
            try {
                var reply = yield system_bus.call (
                    "org.freedesktop.Accounts",
                    user_path,
                    "org.freedesktop.DBus.Properties",
                    "Get",
                    new Variant ("(ss)", "io.elementary.pantheon.AccountsService", "PrefersColorScheme"),
                    new VariantType ("(v)"),
                    DBusCallFlags.NONE,
                    1500,
                    null
                );
                if (disposed) {
                    return;
                }
                var inner = reply.get_child_value (0).get_variant ();
                bool acc_dark = false;
                if (inner.is_of_type (VariantType.INT32)) {
                    acc_dark = (inner.get_int32 () == 1);
                } else if (inner.is_of_type (VariantType.UINT32)) {
                    acc_dark = (inner.get_uint32 () == 1);
                } else {
                    return;
                }
                if (acc_dark != dark_mode) {
                    dark_mode = acc_dark;
                    state_updated ();
                }
            } catch (Error e) {
                // ignore
            }
        }

        private async void probe_gsd_brightness_async () {
            if (session_bus == null || disposed) {
                return;
            }
            try {
                var reply = yield session_bus.call (
                    "org.gnome.SettingsDaemon.Power",
                    "/org/gnome/SettingsDaemon/Power",
                    "org.freedesktop.DBus.Properties",
                    "Get",
                    new Variant ("(ss)", "org.gnome.SettingsDaemon.Power.Screen", "Brightness"),
                    new VariantType ("(v)"),
                    DBusCallFlags.NONE,
                    800,
                    null
                );
                if (disposed) {
                    return;
                }
                var inner = reply.get_child_value (0).get_variant ();
                int pct = inner.get_int32 ();
                if (pct >= 0) {
                    has_brightness = true;
                    brightness = ((double) pct / 100.0).clamp (0.05, 1.0);
                    state_updated ();
                } else {
                    has_brightness = false;
                }
            } catch (Error e) {
                // Desktop without hardware backlight
            }
        }

        // ---- MPRIS (Pure Async, Deduplicated by Unique Owner) ----

        private void setup_mpris_watches () {
            if (session_bus == null) {
                return;
            }
            mpris_owner_sub_id = session_bus.signal_subscribe (
                "org.freedesktop.DBus",
                "org.freedesktop.DBus",
                "NameOwnerChanged",
                "/org/freedesktop/DBus",
                null,
                DBusSignalFlags.NONE,
                (conn, sender, path, iface, sig, parameters) => {
                    if (disposed) {
                        return;
                    }
                    string name = "";
                    string old_owner = "";
                    string new_owner = "";
                    parameters.get ("(sss)", out name, out old_owner, out new_owner);
                    if (!name.has_prefix ("org.mpris.MediaPlayer2.")) {
                        return;
                    }
                    if (new_owner.length > 0) {
                        mpris_name_to_owner.insert (name, new_owner);
                        fetch_mpris_player_async.begin (name, new_owner);
                    } else {
                        string? prev = mpris_name_to_owner.lookup (name);
                        mpris_name_to_owner.remove (name);
                        string target_owner = (prev != null && prev.length > 0) ? prev : old_owner;
                        if (target_owner.length > 0 && !owner_still_has_mpris_name (target_owner)) {
                            mpris_by_owner.remove (target_owner);
                            select_best_mpris_player ();
                        }
                    }
                }
            );

            mpris_props_sub_id = session_bus.signal_subscribe (
                null,
                "org.freedesktop.DBus.Properties",
                "PropertiesChanged",
                "/org/mpris/MediaPlayer2",
                "org.mpris.MediaPlayer2.Player",
                DBusSignalFlags.NONE,
                (conn, sender, path, iface, sig, parameters) => {
                    if (disposed || sender == null || sender.length == 0) {
                        return;
                    }
                    var entry = mpris_by_owner.lookup (sender);
                    if (entry == null) {
                        // Unknown owner, re-discover asynchronously
                        discover_mpris_players_async.begin ();
                        return;
                    }
                    var changed = parameters.get_child_value (1);
                    apply_mpris_player_dict (entry, changed);
                    entry.updated_us = GLib.get_monotonic_time ();
                    select_best_mpris_player ();
                }
            );
        }

        private bool owner_still_has_mpris_name (string owner) {
            bool found = false;
            mpris_name_to_owner.foreach ((k, v) => {
                if (v == owner) {
                    found = true;
                }
            });
            return found;
        }

        private async void discover_mpris_players_async () {
            if (session_bus == null || disposed) {
                return;
            }
            try {
                var reply = yield session_bus.call (
                    "org.freedesktop.DBus",
                    "/org/freedesktop/DBus",
                    "org.freedesktop.DBus",
                    "ListNames",
                    null,
                    new VariantType ("(as)"),
                    DBusCallFlags.NONE,
                    1000,
                    null
                );
                if (disposed) {
                    return;
                }
                var iter = reply.get_child_value (0).iterator ();
                string? name = null;
                while (iter.next ("s", out name)) {
                    if (name != null && name.has_prefix ("org.mpris.MediaPlayer2.")) {
                        resolve_and_fetch_mpris_async.begin (name);
                    }
                }
            } catch (Error e) {
                // ignore
            }
        }

        private async void resolve_and_fetch_mpris_async (string bus_name) {
            if (session_bus == null || disposed) {
                return;
            }
            try {
                var owner_reply = yield session_bus.call (
                    "org.freedesktop.DBus",
                    "/org/freedesktop/DBus",
                    "org.freedesktop.DBus",
                    "GetNameOwner",
                    new Variant ("(s)", bus_name),
                    new VariantType ("(s)"),
                    DBusCallFlags.NONE,
                    800,
                    null
                );
                if (disposed) {
                    return;
                }
                string owner = owner_reply.get_child_value (0).get_string ();
                if (owner.length == 0) {
                    return;
                }
                mpris_name_to_owner.insert (bus_name, owner);
                yield fetch_mpris_player_async (bus_name, owner);
            } catch (Error e) {
                // Player vanished before owner resolved
            }
        }

        private async void fetch_mpris_player_async (string bus_name, string owner) {
            if (session_bus == null || disposed) {
                return;
            }
            try {
                var player_reply = yield session_bus.call (
                    owner,
                    "/org/mpris/MediaPlayer2",
                    "org.freedesktop.DBus.Properties",
                    "GetAll",
                    new Variant ("(s)", "org.mpris.MediaPlayer2.Player"),
                    new VariantType ("(a{sv})"),
                    DBusCallFlags.NONE,
                    800,
                    null
                );
                if (disposed) {
                    return;
                }

                var entry = mpris_by_owner.lookup (owner);
                if (entry == null) {
                    entry = new MprisEntry ();
                    entry.owner = owner;
                    mpris_by_owner.insert (owner, entry);
                }
                entry.bus_name = bus_name;
                entry.updated_us = GLib.get_monotonic_time ();
                apply_mpris_player_dict (entry, player_reply.get_child_value (0));

                // Fetch Identity & DesktopEntry once if missing
                if (entry.identity.length == 0 && entry.desktop_entry.length == 0) {
                    try {
                        var root_reply = yield session_bus.call (
                            owner,
                            "/org/mpris/MediaPlayer2",
                            "org.freedesktop.DBus.Properties",
                            "GetAll",
                            new Variant ("(s)", "org.mpris.MediaPlayer2"),
                            new VariantType ("(a{sv})"),
                            DBusCallFlags.NONE,
                            600,
                            null
                        );
                        if (!disposed) {
                            var rdict = root_reply.get_child_value (0);
                            var id_v = rdict.lookup_value ("Identity", VariantType.STRING);
                            if (id_v != null) {
                                entry.identity = id_v.get_string ().strip ();
                            }
                            var de_v = rdict.lookup_value ("DesktopEntry", VariantType.STRING);
                            if (de_v != null) {
                                entry.desktop_entry = de_v.get_string ().strip ();
                            }
                        }
                    } catch (Error e) {
                        // optional root properties
                    }
                }

                select_best_mpris_player ();
            } catch (Error e) {
                // ignore unreachable player
            }
        }

        private static void apply_mpris_player_dict (MprisEntry entry, Variant dict) {
            var pb = dict.lookup_value ("PlaybackStatus", VariantType.STRING);
            if (pb != null) {
                entry.playing = (pb.get_string ().down () == "playing");
            }
            var meta = dict.lookup_value ("Metadata", new VariantType ("a{sv}"));
            if (meta != null) {
                var t = meta.lookup_value ("xesam:title", VariantType.STRING);
                entry.title = (t != null) ? t.get_string ().strip () : "";

                string artist_str = "";
                var a_arr = meta.lookup_value ("xesam:artist", VariantType.STRING_ARRAY);
                if (a_arr != null && a_arr.n_children () > 0) {
                    artist_str = a_arr.get_child_value (0).get_string ().strip ();
                } else {
                    var a_s = meta.lookup_value ("xesam:artist", VariantType.STRING);
                    if (a_s != null) {
                        artist_str = a_s.get_string ().strip ();
                    }
                }
                entry.artist = artist_str;

                var art = meta.lookup_value ("mpris:artUrl", VariantType.STRING);
                entry.art_url = (art != null) ? art.get_string ().strip () : "";
            }
        }

        private static GLib.Icon? resolve_mpris_app_icon (MprisEntry entry) {
            if (entry.desktop_entry.length > 0) {
                string did = entry.desktop_entry.has_suffix (".desktop")
                    ? entry.desktop_entry
                    : "%s.desktop".printf (entry.desktop_entry);
                var info = new DesktopAppInfo (did);
                if (info != null && info.get_icon () != null) {
                    return info.get_icon ();
                }
            }
            if (entry.bus_name.has_prefix ("org.mpris.MediaPlayer2.")) {
                string tail = entry.bus_name.substring ("org.mpris.MediaPlayer2.".length);
                int dot = tail.index_of_char ('.');
                string app_slug = (dot > 0) ? tail.substring (0, dot) : tail;
                var info = new DesktopAppInfo ("%s.desktop".printf (app_slug.down ()));
                if (info != null && info.get_icon () != null) {
                    return info.get_icon ();
                }
            }
            return new ThemedIcon ("audio-x-generic-symbolic");
        }

        private void select_best_mpris_player () {
            MprisEntry? best = null;
            mpris_by_owner.foreach ((owner, entry) => {
                bool has_content = entry.playing || entry.title.length > 0 || entry.identity.length > 0;
                if (!has_content) {
                    return;
                }
                if (best == null) {
                    best = entry;
                    return;
                }
                if (entry.playing && !best.playing) {
                    best = entry;
                    return;
                }
                if (entry.playing == best.playing) {
                    bool e_titled = entry.title.length > 0;
                    bool b_titled = best.title.length > 0;
                    if (e_titled && !b_titled) {
                        best = entry;
                    } else if (e_titled == b_titled && entry.updated_us > best.updated_us) {
                        best = entry;
                    }
                }
            });

            if (best == null) {
                media = MediaState () {
                    active = false,
                    playing = false,
                    bus_name = "",
                    owner = "",
                    title = "",
                    artist = "",
                    art_url = "",
                    desktop_entry = "",
                    identity = ""
                };
                media_app_icon = null;
            } else {
                media = MediaState () {
                    active = true,
                    playing = best.playing,
                    bus_name = best.bus_name,
                    owner = best.owner,
                    title = best.title.length > 0 ? best.title : (best.identity.length > 0 ? best.identity : "媒体播放"),
                    artist = best.artist.length > 0 ? best.artist : best.identity,
                    art_url = best.art_url,
                    desktop_entry = best.desktop_entry,
                    identity = best.identity
                };
                media_app_icon = resolve_mpris_app_icon (best);
            }
            media_updated ();
            state_updated ();
        }

        public void mpris_command (string method_name) {
            if (!media.active || session_bus == null) {
                return;
            }
            string dest = media.owner.length > 0 ? media.owner : media.bus_name;
            if (dest.length == 0) {
                return;
            }
            session_bus.call.begin (
                dest,
                "/org/mpris/MediaPlayer2",
                "org.mpris.MediaPlayer2.Player",
                method_name,
                null,
                null,
                DBusCallFlags.NONE,
                800,
                null,
                (o, r) => {
                    try {
                        session_bus.call.end (r);
                    } catch (Error e) {
                        // ignore
                    }
                    if (!disposed && media.active) {
                        string bn = media.bus_name;
                        string ow = media.owner;
                        Timeout.add (160, () => {
                            if (!disposed && ow.length > 0) {
                                fetch_mpris_player_async.begin (bn, ow);
                            }
                            return Source.REMOVE;
                        });
                    }
                }
            );
        }

        // ---- Config & Caffeine ----

        private void setup_config_watch () {
            string dir_path = Path.build_filename (Environment.get_user_config_dir (), "pantheon-plus");
            config_path = Path.build_filename (dir_path, "settings.conf");
            DirUtils.create_with_parents (dir_path, 0755);

            try {
                config_monitor = File.new_for_path (dir_path).monitor_directory (FileMonitorFlags.WATCH_MOVES, null);
                config_monitor.changed.connect ((f, other, ev) => {
                    bool match = (f != null && f.get_basename () == "settings.conf") ||
                                 (other != null && other.get_basename () == "settings.conf");
                    if (match) {
                        reload_config ();
                    }
                });
            } catch (Error e) {
                // ignore
            }
        }

        private void setup_caffeine_state_watch () {
            string state_home = Environment.get_variable ("XDG_STATE_HOME")
                ?? Path.build_filename (Environment.get_home_dir (), ".local", "state");
            string state_dir = Path.build_filename (state_home, "pantheon-plus");
            DirUtils.create_with_parents (state_dir, 0755);
            try {
                caffeine_state_monitor = File.new_for_path (state_dir).monitor_directory (FileMonitorFlags.WATCH_MOVES, null);
                caffeine_state_monitor.changed.connect ((f, other, ev) => {
                    bool match = (f != null && f.get_basename () == "caffeine.json") ||
                                 (other != null && other.get_basename () == "caffeine.json");
                    if (match) {
                        refresh_caffeine_async.begin ();
                    }
                });
            } catch (Error e) {
                // ignore
            }
        }

        public void reload_config () {
            bool enabled = false;
            int dur = caffeine_duration_minutes;
            string mode = caffeine_mode;

            try {
                string contents = "";
                if (FileUtils.test (config_path, FileTest.IS_REGULAR) &&
                    FileUtils.get_contents (config_path, out contents)) {
                    foreach (var raw in contents.split ("\n")) {
                        string line = raw.strip ();
                        if (line.length == 0 || line.has_prefix ("#") || line.has_prefix (";") || line.has_prefix ("[")) {
                            continue;
                        }
                        int eq = line.index_of_char ('=');
                        if (eq <= 0) {
                            continue;
                        }
                        string k = line.substring (0, eq).strip ().down ();
                        string v = line.substring (eq + 1).strip ();
                        if (k == "control_center_enabled") {
                            string vl = v.down ();
                            enabled = (vl == "true" || vl == "1" || vl == "yes" || vl == "on");
                        } else if (k == "caffeine_duration_minutes" || k == "caffeine_duration_min") {
                            dur = int.parse (v).clamp (0, 1440);
                        } else if (k == "caffeine_mode" && (v == "idle-sleep" || v == "sleep-only")) {
                            mode = v;
                        }
                    }
                }
            } catch (Error e) {
                // ignore
            }

            bool pref_changed = (dur != caffeine_duration_minutes || mode != caffeine_mode);
            caffeine_duration_minutes = dur;
            caffeine_mode = mode;

            if (enabled != control_center_enabled) {
                control_center_enabled = enabled;
                config_changed ();
            }
            if (pref_changed) {
                caffeine_updated ();
                state_updated ();
            }
        }

        private void save_caffeine_prefs (int minutes, string mode) {
            caffeine_duration_minutes = minutes.clamp (0, 1440);
            caffeine_mode = (mode == "sleep-only") ? "sleep-only" : "idle-sleep";

            try {
                string? dir = Path.get_dirname (config_path);
                if (dir != null && dir.length > 0) {
                    DirUtils.create_with_parents (dir, 0755);
                }
                string existing = "";
                bool existed = false;
                if (FileUtils.test (config_path, FileTest.IS_REGULAR)) {
                    existed = FileUtils.get_contents (config_path, out existing);
                }

                var sb = new StringBuilder ();
                bool wrote_dur = false;
                bool wrote_mode = false;

                if (existed) {
                    string[] lines = existing.split ("\n");
                    int n = lines.length;
                    if (n > 0 && lines[n - 1] == "") {
                        n--;
                    }
                    for (int i = 0; i < n; i++) {
                        string raw = lines[i];
                        string stripped = raw.strip ();
                        int eq = stripped.index_of_char ('=');
                        if (eq > 0 && !stripped.has_prefix ("#") && !stripped.has_prefix (";")) {
                            string k = stripped.substring (0, eq).strip ().down ();
                            if (k == "caffeine_duration_minutes") {
                                sb.append ("caffeine_duration_minutes=").append (caffeine_duration_minutes.to_string ()).append_c ('\n');
                                wrote_dur = true;
                                continue;
                            } else if (k == "caffeine_mode") {
                                sb.append ("caffeine_mode=").append (caffeine_mode).append_c ('\n');
                                wrote_mode = true;
                                continue;
                            }
                        }
                        sb.append (raw).append_c ('\n');
                    }
                }
                if (!wrote_dur) {
                    sb.append ("caffeine_duration_minutes=").append (caffeine_duration_minutes.to_string ()).append_c ('\n');
                }
                if (!wrote_mode) {
                    sb.append ("caffeine_mode=").append (caffeine_mode).append_c ('\n');
                }

                string tmp = "%s.tmp.%d".printf (config_path, (int) Posix.getpid ());
                FileUtils.set_contents (tmp, sb.str);
                if (FileUtils.rename (tmp, config_path) != 0) {
                    FileUtils.unlink (tmp);
                }
            } catch (Error e) {
                warning ("wingpanel-control-center: save settings.conf failed: %s", e.message);
            }
        }

        private static string? resolve_tool (string name) {
            string usr_local_p = Path.build_filename ("/usr/local/bin", name);
            if (FileUtils.test (usr_local_p, FileTest.IS_EXECUTABLE)) {
                return usr_local_p;
            }
            string local_p = Path.build_filename (Environment.get_home_dir (), ".local", "bin", name);
            if (FileUtils.test (local_p, FileTest.IS_EXECUTABLE)) {
                return local_p;
            }
            return Environment.find_program_in_path (name);
        }

        private static string? parse_json_string_field (string json, string key) {
            string needle = "\"%s\"".printf (key);
            int idx = json.index_of (needle);
            if (idx < 0) {
                return null;
            }
            int colon = json.index_of_char (':', idx + needle.length);
            if (colon < 0) {
                return null;
            }
            int q1 = json.index_of_char ('"', colon + 1);
            if (q1 < 0) {
                return null;
            }
            int q2 = json.index_of_char ('"', q1 + 1);
            if (q2 < 0) {
                return null;
            }
            return json.substring (q1 + 1, q2 - q1 - 1);
        }

        private static int parse_json_int_field (string json, string key, int fallback) {
            string needle = "\"%s\"".printf (key);
            int idx = json.index_of (needle);
            if (idx < 0) {
                return fallback;
            }
            int colon = json.index_of_char (':', idx + needle.length);
            if (colon < 0) {
                return fallback;
            }
            int p = colon + 1;
            while (p < json.length && (json[p] == ' ' || json[p] == '\t' || json[p] == '\n')) {
                p++;
            }
            if (p >= json.length || json.substring (p).has_prefix ("null")) {
                return fallback;
            }
            int start = p;
            if (json[p] == '-') {
                p++;
            }
            while (p < json.length && json[p].isdigit ()) {
                p++;
            }
            if (p <= start) {
                return fallback;
            }
            return int.parse (json.substring (start, p - start));
        }

        public async void refresh_caffeine_async () {
            if (disposed || caffeine_query_in_flight) {
                return;
            }
            caffeine_query_in_flight = true;
            string caff_bin = resolve_tool ("pantheon-caffeine") ?? "pantheon-caffeine";
            try {
                var proc = new GLib.Subprocess (
                    SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE,
                    caff_bin, "status", "--json"
                );
                string stdout_buf = "";
                string stderr_buf = "";
                yield proc.communicate_utf8_async (null, null, out stdout_buf, out stderr_buf);
                if (!disposed && stdout_buf != null && stdout_buf.length > 0) {
                    bool is_active = stdout_buf.contains ("\"active\": true") || stdout_buf.contains ("\"active\":true");
                    caffeine_active = is_active;
                    if (is_active) {
                        string? m = parse_json_string_field (stdout_buf, "mode");
                        if (m == "idle-sleep" || m == "sleep-only") {
                            caffeine_mode = m;
                        }
                        int dur = parse_json_int_field (stdout_buf, "duration_minutes", caffeine_duration_minutes);
                        if (dur >= 0) {
                            caffeine_duration_minutes = dur;
                        }
                        caffeine_remaining_seconds = parse_json_int_field (stdout_buf, "remaining_seconds", -1);
                    } else {
                        caffeine_remaining_seconds = -1;
                    }
                    sync_caffeine_countdown_timer ();
                    caffeine_updated ();
                    state_updated ();
                }
            } catch (Error e) {
                // pantheon-caffeine not installed
            } finally {
                caffeine_query_in_flight = false;
            }
        }

        private void sync_caffeine_countdown_timer () {
            if (caffeine_active && caffeine_remaining_seconds > 0) {
                if (caffeine_countdown_id == 0) {
                    caffeine_countdown_id = Timeout.add_seconds (30, () => {
                        if (disposed || !caffeine_active) {
                            caffeine_countdown_id = 0;
                            return Source.REMOVE;
                        }
                        refresh_caffeine_async.begin ();
                        return Source.CONTINUE;
                    });
                }
            } else if (caffeine_countdown_id != 0) {
                Source.remove (caffeine_countdown_id);
                caffeine_countdown_id = 0;
            }
        }

        public string get_caffeine_short_status () {
            if (!caffeine_active) {
                return "已关闭";
            }
            if (caffeine_remaining_seconds < 0) {
                return "常开";
            }
            if (caffeine_remaining_seconds < 60) {
                return "剩 <1 分";
            }
            int mins = (caffeine_remaining_seconds + 59) / 60;
            if (mins < 60) {
                return "剩 %d 分".printf (mins);
            }
            int hrs = mins / 60;
            int rem = mins % 60;
            if (rem == 0) {
                return "剩 %d 小时".printf (hrs);
            }
            return "剩 %d时%d分".printf (hrs, rem);
        }

        public void set_caffeine (bool enable, int duration_override = -1, string? mode_override = null) {
            int target_dur = (duration_override >= 0) ? duration_override : caffeine_duration_minutes;
            string target_mode = (mode_override != null && (mode_override == "idle-sleep" || mode_override == "sleep-only"))
                ? mode_override
                : caffeine_mode;

            save_caffeine_prefs (target_dur, target_mode);

            caffeine_active = enable;
            caffeine_remaining_seconds = (enable && target_dur > 0) ? target_dur * 60 : -1;
            caffeine_updated ();
            state_updated ();

            run_caffeine_command_async.begin (enable, target_dur, target_mode);
        }

        public void apply_caffeine_duration (int minutes) {
            save_caffeine_prefs (minutes, caffeine_mode);
            if (caffeine_active) {
                set_caffeine (true, minutes, caffeine_mode);
            } else {
                caffeine_updated ();
                state_updated ();
            }
        }

        public void apply_caffeine_mode (string mode) {
            string valid = (mode == "sleep-only") ? "sleep-only" : "idle-sleep";
            save_caffeine_prefs (caffeine_duration_minutes, valid);
            if (caffeine_active) {
                set_caffeine (true, caffeine_duration_minutes, valid);
            } else {
                caffeine_updated ();
                state_updated ();
            }
        }

        public void toggle_caffeine () {
            set_caffeine (!caffeine_active);
        }

        private async void run_caffeine_command_async (bool enable, int minutes, string mode) {
            string caff_bin = resolve_tool ("pantheon-caffeine") ?? "pantheon-caffeine";
            try {
                GLib.Subprocess proc;
                if (enable) {
                    proc = new GLib.Subprocess (
                        SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE,
                        caff_bin, "on", "--minutes", minutes.to_string (), "--mode", mode
                    );
                } else {
                    proc = new GLib.Subprocess (
                        SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE,
                        caff_bin, "off"
                    );
                }
                yield proc.wait_async (null);
            } catch (Error e) {
                warning ("wingpanel-control-center: pantheon-caffeine failed: %s", e.message);
            }
            if (!disposed) {
                yield refresh_caffeine_async ();
            }
        }

        // ---- Toggles & Brightness ----

        public void toggle_dnd () {
            dnd_enabled = !dnd_enabled;
            if (notif_settings != null) {
                notif_settings.set_boolean ("do-not-disturb", dnd_enabled);
            }
            state_updated ();
        }

        public void toggle_night_light () {
            night_light = !night_light;
            if (color_settings != null) {
                color_settings.set_boolean ("night-light-enabled", night_light);
            }
            state_updated ();
        }

        public void toggle_dark_mode () {
            dark_mode = !dark_mode;
            string want = dark_mode ? "prefer-dark" : "default";
            if (gnome_iface_settings != null) {
                gnome_iface_settings.set_string ("color-scheme", want);
            }
            if (elem_iface_settings != null) {
                elem_iface_settings.set_string ("color-scheme", want);
            }
            if (elem_prefers_settings != null) {
                elem_prefers_settings.set_string ("color-scheme", want);
            }

            if (system_bus != null) {
                string user_path = "/org/freedesktop/Accounts/User%u".printf ((uint) Posix.getuid ());
                system_bus.call.begin (
                    "org.freedesktop.Accounts",
                    user_path,
                    "org.freedesktop.DBus.Properties",
                    "Set",
                    new Variant (
                        "(ssv)",
                        "io.elementary.pantheon.AccountsService",
                        "PrefersColorScheme",
                        new Variant.int32 (dark_mode ? 1 : 0)
                    ),
                    null,
                    DBusCallFlags.NONE,
                    1500,
                    null
                );
            }
            state_updated ();
        }

        public void set_brightness_fraction (double frac) {
            brightness = frac.clamp (0.05, 1.0);
            int pct = (int) Math.round (brightness * 100.0);
            if (session_bus != null) {
                session_bus.call.begin (
                    "org.gnome.SettingsDaemon.Power",
                    "/org/gnome/SettingsDaemon/Power",
                    "org.freedesktop.DBus.Properties",
                    "Set",
                    new Variant ("(ssv)", "org.gnome.SettingsDaemon.Power.Screen", "Brightness", new Variant.int32 (pct)),
                    null,
                    DBusCallFlags.NONE,
                    800,
                    null,
                    (o, r) => {
                        try {
                            session_bus.call.end (r);
                        } catch (Error e) {
                            run_async_fire ({ "brightnessctl", "set", "%d%%".printf (pct) });
                        }
                    }
                );
            } else {
                run_async_fire ({ "brightnessctl", "set", "%d%%".printf (pct) });
            }
        }

        // ---- Non-blocking refresh on popover open ----

        public void refresh_all () {
            if (gnome_iface_settings != null) {
                dark_mode = (gnome_iface_settings.get_string ("color-scheme").down () == "prefer-dark");
            }
            if (color_settings != null) {
                night_light = color_settings.get_boolean ("night-light-enabled");
            }
            if (notif_settings != null) {
                dnd_enabled = notif_settings.get_boolean ("do-not-disturb");
            }
            if (has_brightness && backlight_dir.length > 0) {
                read_sysfs_brightness ();
            } else if (has_brightness) {
                probe_gsd_brightness_async.begin ();
            }
            refresh_caffeine_async.begin ();
            state_updated ();
        }

        // ---- Utilities & Session Actions ----

        private static void run_async_fire (string[] argv) {
            try {
                Process.spawn_async (
                    null,
                    argv,
                    Environ.get (),
                    SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                    null,
                    null
                );
            } catch (Error e) {
                // ignore
            }
        }

        public void trigger_screenshot () {
            if (FileUtils.test ("/usr/local/bin/pantheon-snip-trigger", FileTest.IS_EXECUTABLE)) {
                run_async_fire ({ "/usr/local/bin/pantheon-snip-trigger" });
                return;
            }
            string? snip_trigger = resolve_tool ("pantheon-snip-trigger");
            if (snip_trigger != null) {
                run_async_fire ({ snip_trigger });
                return;
            }
            string? snip_bin = resolve_tool ("pantheon-snip");
            if (snip_bin != null) {
                run_async_fire ({ snip_bin });
            } else {
                run_async_fire ({ "io.elementary.screenshot" });
            }
        }

        public void trigger_clipboard () {
            string local_ui = Path.build_filename (Environment.get_home_dir (), ".local", "bin", "pantheon-clip-ui");
            if (FileUtils.test (local_ui, FileTest.IS_EXECUTABLE)) {
                run_async_fire ({ local_ui });
            } else if (Environment.find_program_in_path ("pantheon-clip-ui") != null) {
                run_async_fire ({ "pantheon-clip-ui" });
            } else {
                run_async_fire ({ "pantheon-clip" });
            }
        }

        public void trigger_overview () {
            if (session_bus != null) {
                session_bus.call.begin (
                    "org.pantheon.gala",
                    "/org/pantheon/gala",
                    "org.pantheon.gala",
                    "PerformAction",
                    new Variant ("(i)", 1),
                    null,
                    DBusCallFlags.NONE,
                    800,
                    null
                );
            } else {
                run_async_fire ({
                    "gdbus", "call", "--session",
                    "--dest", "org.pantheon.gala",
                    "--object-path", "/org/pantheon/gala",
                    "--method", "org.pantheon.gala.PerformAction", "1"
                });
            }
        }

        public void open_settings (string? uri = null) {
            if (Environment.find_program_in_path ("io.elementary.settings") != null) {
                if (uri != null && uri.length > 0) {
                    run_async_fire ({ "io.elementary.settings", uri });
                } else {
                    run_async_fire ({ "io.elementary.settings" });
                }
            } else {
                string plus_bin = resolve_tool ("pantheon-plus") ?? "pantheon-plus";
                run_async_fire ({ plus_bin });
            }
        }

        public void lock_screen () {
            run_async_fire ({ "loginctl", "lock-session" });
        }

        public void suspend_system () {
            run_async_fire ({ "loginctl", "suspend" });
        }

        public void logout_session () {
            if (session_bus != null) {
                session_bus.call.begin (
                    "org.gnome.SessionManager",
                    "/org/gnome/SessionManager",
                    "org.gnome.SessionManager",
                    "Logout",
                    new Variant ("(u)", 0),
                    null,
                    DBusCallFlags.NONE,
                    1500,
                    null,
                    (o, r) => {
                        try {
                            session_bus.call.end (r);
                        } catch (Error e) {
                            run_async_fire ({ "loginctl", "terminate-user", Environment.get_user_name () });
                        }
                    }
                );
            } else {
                run_async_fire ({ "loginctl", "terminate-user", Environment.get_user_name () });
            }
        }

        public void reboot_system () {
            if (session_bus != null) {
                session_bus.call.begin (
                    "org.gnome.SessionManager",
                    "/org/gnome/SessionManager",
                    "org.gnome.SessionManager",
                    "Reboot",
                    null,
                    null,
                    DBusCallFlags.NONE,
                    1500,
                    null,
                    (o, r) => {
                        try {
                            session_bus.call.end (r);
                        } catch (Error e) {
                            run_async_fire ({ "systemctl", "reboot" });
                        }
                    }
                );
            } else {
                run_async_fire ({ "systemctl", "reboot" });
            }
        }

        public void shutdown_system () {
            if (session_bus != null) {
                session_bus.call.begin (
                    "org.gnome.SessionManager",
                    "/org/gnome/SessionManager",
                    "org.gnome.SessionManager",
                    "Shutdown",
                    null,
                    null,
                    DBusCallFlags.NONE,
                    1500,
                    null,
                    (o, r) => {
                        try {
                            session_bus.call.end (r);
                        } catch (Error e) {
                            run_async_fire ({ "systemctl", "poweroff" });
                        }
                    }
                );
            } else {
                run_async_fire ({ "systemctl", "poweroff" });
            }
        }

        public void open_power_dialog () {
            shutdown_system ();
        }

#if WINGPANEL_GTK3
        public void toggle_wifi () {
            wifi_enabled = !wifi_enabled;
            wifi_ssid = wifi_enabled ? "正在开启..." : "已关闭";
            run_async_fire ({ "nmcli", "radio", "wifi", wifi_enabled ? "on" : "off" });
            state_updated ();
        }

        public void toggle_bluetooth () {
            bt_enabled = !bt_enabled;
            run_async_fire ({ "bluetoothctl", "power", bt_enabled ? "on" : "off" });
            state_updated ();
        }

        public void set_volume_fraction (double frac) {
            volume = frac.clamp (0.0, 1.0);
            int pct = (int) Math.round (volume * 100.0);
            run_async_fire ({ "wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "%d%%".printf (pct) });
        }

        public void toggle_mute () {
            muted = !muted;
            run_async_fire ({ "wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle" });
            state_updated ();
        }
#endif
    }
}
