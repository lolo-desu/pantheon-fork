/*
 * AudioBackend.vala — Pure asynchronous PipeWire/PulseAudio backend (0 subprocesses, 0 polling)
 * Manages default output sink (up to 150% via io.elementary.desktop.wingpanel.sound max-volume),
 * output device switching, per-application volume mixer (SINK_INPUT with channel balance preservation),
 * and default input source (microphone) gain/mute.
 * SPDX-License-Identifier: MIT
 */

namespace PantheonControlCenter {

    public class AudioDevice : GLib.Object {
        public uint32 index { get; set; }
        public string name { get; set; default = ""; }
        public string description { get; set; default = ""; }
        public string display_name { get; set; default = ""; }
        public string icon_name { get; set; default = "audio-speakers-symbolic"; }
        public bool is_default { get; set; default = false; }
        public bool muted { get; set; default = false; }
        public double volume { get; set; default = 0.5; }
        public PulseAudio.CVolume cvolume;
        public uint8 channels { get; set; default = 2; }
        public bool is_input { get; set; default = false; }

        public AudioDevice (uint32 index, string name, bool is_input = false) {
            this.index = index;
            this.name = name;
            this.is_input = is_input;
        }
    }

    public class AppAudioStream : GLib.Object {
        public uint32 index { get; construct; }
        public string app_name { get; set; default = ""; }
        public string media_name { get; set; default = ""; }
        public string icon_name { get; set; default = "audio-x-generic-symbolic"; }
        public GLib.Icon? gicon { get; set; default = null; }
        public double volume { get; set; default = 1.0; }
        public PulseAudio.CVolume cvolume;
        public uint8 channels { get; set; default = 2; }
        public bool muted { get; set; default = false; }
        public bool corked { get; set; default = false; }

        public AppAudioStream (uint32 index) {
            Object (index: index);
        }
    }

    public class AudioBackend : GLib.Object {
        public const double ABS_MAX_VOLUME = 1.5;

        public signal void state_changed ();
        public signal void devices_changed ();
        public signal void streams_changed ();

        public bool ready { get; private set; default = false; }
        public double volume { get; private set; default = 0.5; }
        public bool muted { get; private set; default = false; }
        public double max_volume { get; private set; default = 1.0; }
        public string default_sink_name { get; private set; default = ""; }
        public string default_sink_label { get; private set; default = "默认输出"; }

        public bool has_input { get; private set; default = false; }
        public double input_volume { get; private set; default = 1.0; }
        public bool input_muted { get; private set; default = false; }
        public string default_source_name { get; private set; default = ""; }
        public string default_source_label { get; private set; default = "麦克风"; }

        private class CachedDesktopInfo : GLib.Object {
            public DesktopAppInfo? info;
            public CachedDesktopInfo (DesktopAppInfo? info) {
                this.info = info;
            }
        }

        private class CachedStreamIcon : GLib.Object {
            public GLib.Icon gicon;
            public string icon_name;
            public CachedStreamIcon (GLib.Icon gicon, string icon_name) {
                this.gicon = gicon;
                this.icon_name = icon_name;
            }
        }

        private PulseAudio.GLibMainLoop? loop = null;
        private PulseAudio.Context? context = null;
        private GLib.Settings? sound_settings = null;

        private Gee.HashMap<uint32, AudioDevice> sinks;
        private Gee.HashMap<uint32, AudioDevice> sources;
        private Gee.HashMap<uint32, AppAudioStream> streams;
        private Gee.HashMap<string, CachedDesktopInfo> desktop_info_cache;
        private Gee.HashMap<string, CachedStreamIcon> stream_icon_cache;

        private uint reconnect_timer_id = 0;
        private uint devices_idle_id = 0;
        private uint streams_idle_id = 0;
        private bool disposed = false;

        public AudioBackend () {
            sinks = new Gee.HashMap<uint32, AudioDevice> ();
            sources = new Gee.HashMap<uint32, AudioDevice> ();
            streams = new Gee.HashMap<uint32, AppAudioStream> ();
            desktop_info_cache = new Gee.HashMap<string, CachedDesktopInfo> ();
            stream_icon_cache = new Gee.HashMap<string, CachedStreamIcon> ();

            init_sound_settings ();

#if WINGPANEL_GTK3
            var default_theme = Gtk.IconTheme.get_default ();
            if (default_theme != null) {
                default_theme.changed.connect (() => {
                    stream_icon_cache.clear ();
                });
            }
#else
            var display = Gdk.Display.get_default ();
            if (display != null) {
                Gtk.IconTheme.get_for_display (display).changed.connect (() => {
                    stream_icon_cache.clear ();
                });
            }
#endif

            loop = new PulseAudio.GLibMainLoop ();
            connect_to_pulse ();
        }

        public override void dispose () {
            disposed = true;
            if (reconnect_timer_id != 0) {
                Source.remove (reconnect_timer_id);
                reconnect_timer_id = 0;
            }
            if (devices_idle_id != 0) {
                Source.remove (devices_idle_id);
                devices_idle_id = 0;
            }
            if (streams_idle_id != 0) {
                Source.remove (streams_idle_id);
                streams_idle_id = 0;
            }
            if (context != null) {
                context.set_state_callback (null);
                context.set_subscribe_callback (null);
                context.disconnect ();
                context = null;
            }
            loop = null;
            base.dispose ();
        }

        private void init_sound_settings () {
            unowned var src = SettingsSchemaSource.get_default ();
            if (src == null) {
                return;
            }
            var schema = src.lookup ("io.elementary.desktop.wingpanel.sound", true);
            if (schema != null && schema.has_key ("max-volume")) {
                sound_settings = new GLib.Settings ("io.elementary.desktop.wingpanel.sound");
                read_max_volume ();
                sound_settings.changed["max-volume"].connect (() => {
                    read_max_volume ();
                    state_changed ();
                });
            }
        }

        private void read_max_volume () {
            if (sound_settings == null) {
                max_volume = 1.0;
                return;
            }
            double pct = sound_settings.get_double ("max-volume");
            max_volume = (pct / 100.0).clamp (1.0, ABS_MAX_VOLUME);
        }

        public double get_effective_max_volume () {
            double upper = max_volume.clamp (1.0, ABS_MAX_VOLUME);
            if (volume > upper + 0.005) {
                return ABS_MAX_VOLUME;
            }
            return upper;
        }

        private void connect_to_pulse () {
            if (disposed || loop == null) {
                return;
            }
            if (context != null) {
                context.set_state_callback (null);
                context.set_subscribe_callback (null);
                context.disconnect ();
                context = null;
            }

            var props = new PulseAudio.Proplist ();
            props.sets (PulseAudio.Proplist.PROP_APPLICATION_ID, "io.elementary.wingpanel.control-center");
            props.sets (PulseAudio.Proplist.PROP_APPLICATION_NAME, "Pantheon Control Center");

            context = new PulseAudio.Context (loop.get_api (), null, props);
            context.set_state_callback (on_context_state);

            if (context.connect (null, PulseAudio.Context.Flags.NOFAIL, null) < 0) {
                schedule_reconnect ();
            }
        }

        private void schedule_reconnect () {
            if (disposed || reconnect_timer_id != 0) {
                return;
            }
            reconnect_timer_id = Timeout.add_seconds (2, () => {
                reconnect_timer_id = 0;
                if (!disposed) {
                    connect_to_pulse ();
                }
                return Source.REMOVE;
            });
        }

        private void on_context_state (PulseAudio.Context c) {
            if (disposed) {
                return;
            }
            switch (c.get_state ()) {
                case PulseAudio.Context.State.READY:
                    ready = true;
                    c.set_subscribe_callback (on_subscription_event);
                    c.subscribe (
                        PulseAudio.Context.SubscriptionMask.SINK |
                        PulseAudio.Context.SubscriptionMask.SOURCE |
                        PulseAudio.Context.SubscriptionMask.SINK_INPUT |
                        PulseAudio.Context.SubscriptionMask.SERVER
                    );
                    c.get_server_info (on_server_info);
                    c.get_sink_info_list (on_sink_info);
                    c.get_source_info_list (on_source_info);
                    c.get_sink_input_info_list (on_sink_input_info);
                    break;

                case PulseAudio.Context.State.FAILED:
                case PulseAudio.Context.State.TERMINATED:
                    ready = false;
                    sinks.clear ();
                    sources.clear ();
                    streams.clear ();
                    has_input = false;
                    schedule_devices_changed ();
                    schedule_streams_changed ();
                    state_changed ();
                    schedule_reconnect ();
                    break;

                default:
                    break;
            }
        }

        private void on_subscription_event (PulseAudio.Context c, PulseAudio.Context.SubscriptionEventType t, uint32 idx) {
            if (disposed || !ready) {
                return;
            }
            var facility = t & PulseAudio.Context.SubscriptionEventType.FACILITY_MASK;
            var ev_type = t & PulseAudio.Context.SubscriptionEventType.TYPE_MASK;

            switch (facility) {
                case PulseAudio.Context.SubscriptionEventType.SINK:
                    if (ev_type == PulseAudio.Context.SubscriptionEventType.REMOVE) {
                        sinks.unset (idx);
                        sync_default_sink_state ();
                        schedule_devices_changed ();
                    } else {
                        c.get_sink_info_by_index (idx, on_sink_info);
                    }
                    break;

                case PulseAudio.Context.SubscriptionEventType.SOURCE:
                    if (ev_type == PulseAudio.Context.SubscriptionEventType.REMOVE) {
                        sources.unset (idx);
                        sync_default_source_state ();
                    } else {
                        c.get_source_info_by_index (idx, on_source_info);
                    }
                    break;

                case PulseAudio.Context.SubscriptionEventType.SINK_INPUT:
                    if (ev_type == PulseAudio.Context.SubscriptionEventType.REMOVE) {
                        if (streams.unset (idx)) {
                            schedule_streams_changed ();
                        }
                    } else {
                        c.get_sink_input_info (idx, on_sink_input_info);
                    }
                    break;

                case PulseAudio.Context.SubscriptionEventType.SERVER:
                    c.get_server_info (on_server_info);
                    break;

                default:
                    break;
            }
        }

        private void on_server_info (PulseAudio.Context c, PulseAudio.ServerInfo? info) {
            if (disposed || info == null) {
                return;
            }
            string new_sink = info.default_sink_name ?? "";
            string new_source = info.default_source_name ?? "";

            bool sink_changed = (new_sink != default_sink_name);
            default_sink_name = new_sink;
            default_source_name = new_source;

            foreach (var dev in sinks.values) {
                dev.is_default = (dev.name == default_sink_name);
            }
            foreach (var src in sources.values) {
                src.is_default = (src.name == default_source_name);
            }

            sync_default_sink_state ();
            sync_default_source_state ();
            if (sink_changed) {
                schedule_devices_changed ();
            }
        }

        private static string format_device_name (string? desc, PulseAudio.Proplist proplist, string fallback_name) {
            unowned string? node_desc = proplist.gets ("node.description");
            unowned string? dev_desc = proplist.gets (PulseAudio.Proplist.PROP_DEVICE_DESCRIPTION);
            unowned string? prod_name = proplist.gets (PulseAudio.Proplist.PROP_DEVICE_PRODUCT_NAME);

            string raw = "";
            if (node_desc != null && node_desc.strip ().length > 0) {
                raw = node_desc.strip ();
            } else if (desc != null && desc.strip ().length > 0) {
                raw = desc.strip ();
            } else if (dev_desc != null && dev_desc.strip ().length > 0) {
                raw = dev_desc.strip ();
            } else if (prod_name != null && prod_name.strip ().length > 0) {
                raw = prod_name.strip ();
            } else {
                raw = fallback_name;
            }

            return raw;
        }

        private static string pick_device_icon (PulseAudio.Proplist proplist, string name, bool is_input) {
            if (is_input) {
                return "audio-input-microphone-symbolic";
            }
            unowned string? icon = proplist.gets (PulseAudio.Proplist.PROP_DEVICE_ICON_NAME);
            unowned string? form = proplist.gets (PulseAudio.Proplist.PROP_DEVICE_FORM_FACTOR);
            string low = name.down ();
            if ((form != null && (form.contains ("headphone") || form.contains ("headset"))) ||
                low.contains ("bluez") || low.contains ("headset") || low.contains ("headphone")) {
                return "audio-headphones-symbolic";
            }
            if (low.contains ("hdmi") || low.contains ("displayport")) {
                return "video-display-symbolic";
            }
            if (icon != null && icon.contains ("bluetooth")) {
                return "audio-headphones-symbolic";
            }
            return "audio-speakers-symbolic";
        }

        private static double cvolume_to_fraction (PulseAudio.CVolume cvol) {
            if (!cvol.valid () || cvol.channels == 0) {
                return 0.0;
            }
            double frac = (double) (cvol.max () - PulseAudio.Volume.MUTED) /
                          (double) (PulseAudio.Volume.NORM - PulseAudio.Volume.MUTED);
            return frac.clamp (0.0, ABS_MAX_VOLUME);
        }

        private static PulseAudio.CVolume scale_cvolume (PulseAudio.CVolume orig, uint8 fallback_ch, double frac) {
            double clamped = frac.clamp (0.0, ABS_MAX_VOLUME);
            PulseAudio.Volume pa_vol = (PulseAudio.Volume) Math.round (
                clamped * (double) (PulseAudio.Volume.NORM - PulseAudio.Volume.MUTED)
            ) + PulseAudio.Volume.MUTED;

            PulseAudio.CVolume cvol = orig;
            if (!cvol.valid () || cvol.channels == 0) {
                uint8 ch = fallback_ch > 0 ? fallback_ch : 2;
                cvol.set (ch, pa_vol);
            } else if (cvol.max () == 0) {
                cvol.set (cvol.channels, pa_vol);
            } else {
                cvol.scale (pa_vol);
            }
            return cvol;
        }

        private void on_sink_info (PulseAudio.Context c, PulseAudio.SinkInfo? info, int eol) {
            if (disposed || eol != 0 || info == null) {
                return;
            }
            // Skip dummy null sinks if real ones exist, unless it's currently the default
            if (info.name == "auto_null" && info.name != default_sink_name) {
                return;
            }

            AudioDevice? dev = sinks[info.index];
            bool is_new = (dev == null);
            if (is_new) {
                dev = new AudioDevice (info.index, info.name, false);
                sinks[info.index] = dev;
            }

            string prev_name = dev.display_name;
            bool prev_def = dev.is_default;

            dev.name = info.name;
            dev.description = info.description ?? info.name;
            dev.display_name = format_device_name (info.description, info.proplist, info.name);
            dev.icon_name = pick_device_icon (info.proplist, info.name, false);
            dev.is_default = (info.name == default_sink_name);
            dev.muted = (info.mute != 0);
            dev.cvolume = info.volume;
            dev.channels = info.channel_map.channels > 0 ? info.channel_map.channels : info.volume.channels;
            dev.volume = cvolume_to_fraction (info.volume);

            if (dev.is_default) {
                sync_default_sink_state ();
            }
            if (is_new || prev_name != dev.display_name || prev_def != dev.is_default) {
                schedule_devices_changed ();
            }
        }

        private void on_source_info (PulseAudio.Context c, PulseAudio.SourceInfo? info, int eol) {
            if (disposed || eol != 0 || info == null) {
                return;
            }
            // Exclude monitor sources
            if (info.monitor_of_sink != PulseAudio.INVALID_INDEX || info.name.has_suffix (".monitor")) {
                sources.unset (info.index);
                return;
            }

            AudioDevice? dev = sources[info.index];
            if (dev == null) {
                dev = new AudioDevice (info.index, info.name, true);
                sources[info.index] = dev;
            }

            dev.name = info.name;
            dev.description = info.description ?? info.name;
            dev.display_name = format_device_name (info.description, info.proplist, info.name);
            dev.icon_name = "audio-input-microphone-symbolic";
            dev.is_default = (info.name == default_source_name);
            dev.muted = (info.mute != 0);
            dev.cvolume = info.volume;
            dev.channels = info.channel_map.channels > 0 ? info.channel_map.channels : info.volume.channels;
            dev.volume = cvolume_to_fraction (info.volume).clamp (0.0, 1.0);

            sync_default_source_state ();
        }

        private AudioDevice? get_default_sink_device () {
            foreach (var dev in sinks.values) {
                if (dev.name == default_sink_name) {
                    return dev;
                }
            }
            foreach (var dev in sinks.values) {
                return dev;
            }
            return null;
        }

        private AudioDevice? get_default_source_device () {
            foreach (var dev in sources.values) {
                if (dev.name == default_source_name) {
                    return dev;
                }
            }
            foreach (var dev in sources.values) {
                return dev;
            }
            return null;
        }

        private void sync_default_sink_state () {
            var dev = get_default_sink_device ();
            if (dev != null) {
                volume = dev.volume;
                muted = dev.muted;
                default_sink_label = dev.display_name;
            } else {
                default_sink_label = "无输出设备";
            }
            state_changed ();
        }

        private void sync_default_source_state () {
            var dev = get_default_source_device ();
            if (dev != null) {
                has_input = true;
                input_volume = dev.volume.clamp (0.0, 1.0);
                input_muted = dev.muted;
                default_source_label = dev.display_name;
            } else {
                has_input = false;
                input_volume = 0.0;
                input_muted = true;
                default_source_label = "无输入设备";
            }
            state_changed ();
        }

        private static bool should_ignore_sink_input (PulseAudio.SinkInputInfo info) {
            if (info.has_volume == 0 || info.volume_writable == 0) {
                return true;
            }

            unowned string? role = info.proplist.gets (PulseAudio.Proplist.PROP_MEDIA_ROLE);
            if (role == "event" || role == "abstract") {
                return true;
            }

            unowned string? app_id = info.proplist.gets (PulseAudio.Proplist.PROP_APPLICATION_ID);
            if (app_id != null) {
                if (app_id == "org.PulseAudio.pavucontrol" ||
                    app_id == "io.elementary.desktop.wingpanel.sound" ||
                    app_id == "org.wingpanel.indicator.sound" ||
                    app_id == "wingpanel-indicator-sound" ||
                    app_id == "io.elementary.wingpanel.control-center") {
                    return true;
                }
            }

            if (info.proplist.gets ("stream.monitor") != null) {
                return true;
            }

            unowned string? media_name = info.proplist.gets (PulseAudio.Proplist.PROP_MEDIA_NAME);
            if (media_name == "Peak detect" || media_name == "audio-volume-change") {
                return true;
            }

            return false;
        }

        private static DesktopAppInfo? lookup_desktop_info (string? app_id, string? binary) {
            if (app_id != null && app_id != "") {
                var desktop_id = app_id.has_suffix (".desktop") ? app_id : @"$(app_id).desktop";
                var info = new DesktopAppInfo (desktop_id);
                if (info != null) {
                    return info;
                }
            }

            if (binary != null && binary != "") {
                if (binary != "wine64-preloader" && binary != "wine-preloader" &&
                    binary != "python" && binary != "python3" && binary != "java" &&
                    binary != "electron" && binary != "node" && binary != "bash" && binary != "sh") {
                    var base_bin = Path.get_basename (binary);
                    var info = new DesktopAppInfo (@"$(base_bin).desktop");
                    if (info != null) {
                        return info;
                    }
                }
            }

            return null;
        }

        private DesktopAppInfo? lookup_desktop_info_cached (string? app_id, string? binary) {
            string key = "%s\x1f%s".printf (app_id ?? "", binary ?? "");
            if (desktop_info_cache.has_key (key)) {
                return desktop_info_cache[key].info;
            }
            var info = lookup_desktop_info (app_id, binary);
            desktop_info_cache[key] = new CachedDesktopInfo (info);
            return info;
        }

        private static GLib.Icon resolve_stream_icon (PulseAudio.SinkInputInfo info, DesktopAppInfo? desktop_info, string app_name, out string icon_name) {
#if WINGPANEL_GTK3
            Gtk.IconTheme? theme = Gtk.IconTheme.get_default ();
#else
            var display = Gdk.Display.get_default ();
            Gtk.IconTheme? theme = (display != null) ? Gtk.IconTheme.get_for_display (display) : null;
#endif

            unowned string? raw_icon = info.proplist.gets (PulseAudio.Proplist.PROP_APPLICATION_ICON_NAME);
            if (raw_icon != null && raw_icon != "" && (theme == null || theme.has_icon (raw_icon))) {
                icon_name = raw_icon;
                return new ThemedIcon (raw_icon);
            }

            if (desktop_info != null) {
                var dicon = desktop_info.get_icon ();
                if (dicon != null) {
                    icon_name = dicon.to_string () ?? "audio-x-generic-symbolic";
                    return dicon;
                }
            }

            unowned string? binary = info.proplist.gets (PulseAudio.Proplist.PROP_APPLICATION_PROCESS_BINARY);
            if (binary != null && binary != "" && theme != null) {
                var base_bin = Path.get_basename (binary);
                if (theme.has_icon (base_bin)) {
                    icon_name = base_bin;
                    return new ThemedIcon (base_bin);
                }
            }

            if (app_name != "" && theme != null) {
                var lower = app_name.down ().strip ();
                if (theme.has_icon (lower)) {
                    icon_name = lower;
                    return new ThemedIcon (lower);
                }
            }

            icon_name = "audio-x-generic-symbolic";
            return new ThemedIcon (icon_name);
        }

        private GLib.Icon resolve_stream_icon_cached (PulseAudio.SinkInputInfo info, DesktopAppInfo? desktop_info, string app_name, out string icon_name) {
            unowned string? raw_icon = info.proplist.gets (PulseAudio.Proplist.PROP_APPLICATION_ICON_NAME);
            unowned string? app_id = info.proplist.gets (PulseAudio.Proplist.PROP_APPLICATION_ID);
            unowned string? binary = info.proplist.gets (PulseAudio.Proplist.PROP_APPLICATION_PROCESS_BINARY);
            string key = "%s\x1f%s\x1f%s\x1f%s".printf (raw_icon ?? "", app_id ?? "", binary ?? "", app_name);

            if (stream_icon_cache.has_key (key)) {
                var cached = stream_icon_cache[key];
                icon_name = cached.icon_name;
                return cached.gicon;
            }

            string resolved_name;
            var resolved_icon = resolve_stream_icon (info, desktop_info, app_name, out resolved_name);
            stream_icon_cache[key] = new CachedStreamIcon (resolved_icon, resolved_name);
            icon_name = resolved_name;
            return resolved_icon;
        }

        private void on_sink_input_info (PulseAudio.Context c, PulseAudio.SinkInputInfo? info, int eol) {
            if (disposed || eol != 0 || info == null) {
                return;
            }

            if (should_ignore_sink_input (info)) {
                if (streams.unset (info.index)) {
                    schedule_streams_changed ();
                }
                return;
            }

            unowned string? raw_app_name = info.proplist.gets (PulseAudio.Proplist.PROP_APPLICATION_NAME);
            unowned string? raw_media_name = info.proplist.gets (PulseAudio.Proplist.PROP_MEDIA_NAME);
            unowned string? raw_app_id = info.proplist.gets (PulseAudio.Proplist.PROP_APPLICATION_ID);
            unowned string? raw_binary = info.proplist.gets (PulseAudio.Proplist.PROP_APPLICATION_PROCESS_BINARY);

            var desktop_info = lookup_desktop_info_cached (raw_app_id, raw_binary);

            string display_name = "";
            if (raw_app_name != null && raw_app_name.strip () != "") {
                display_name = raw_app_name.strip ();
            } else if (desktop_info != null && desktop_info.get_display_name () != "") {
                display_name = desktop_info.get_display_name ();
            } else if (raw_media_name != null && raw_media_name.strip () != "") {
                display_name = raw_media_name.strip ();
            } else if (raw_binary != null && raw_binary.strip () != "") {
                display_name = Path.get_basename (raw_binary.strip ());
            } else if (info.name != null && info.name.strip () != "") {
                display_name = info.name.strip ();
            } else {
                display_name = "应用程序";
            }

            string media_title = (raw_media_name != null) ? raw_media_name.strip () : "";
            string resolved_icon_name;
            var resolved_gicon = resolve_stream_icon_cached (info, desktop_info, display_name, out resolved_icon_name);

            AppAudioStream? stream = streams[info.index];
            if (stream == null) {
                stream = new AppAudioStream (info.index);
                streams[info.index] = stream;
            }

            stream.app_name = display_name;
            stream.media_name = media_title;
            stream.icon_name = resolved_icon_name;
            stream.gicon = resolved_gicon;
            stream.cvolume = info.volume;
            stream.channels = info.channel_map.channels > 0 ? info.channel_map.channels : info.volume.channels;
            stream.volume = cvolume_to_fraction (info.volume);
            stream.muted = (info.mute != 0);
            stream.corked = (info.corked != 0);

            schedule_streams_changed ();
        }

        private void schedule_devices_changed () {
            if (devices_idle_id != 0) {
                return;
            }
            devices_idle_id = Idle.add (() => {
                devices_idle_id = 0;
                if (!disposed) {
                    devices_changed ();
                }
                return Source.REMOVE;
            });
        }

        private void schedule_streams_changed () {
            if (streams_idle_id != 0) {
                return;
            }
            streams_idle_id = Idle.add (() => {
                streams_idle_id = 0;
                if (!disposed) {
                    streams_changed ();
                }
                return Source.REMOVE;
            });
        }

        // ---- Public API ----

        public Gee.ArrayList<AudioDevice> get_output_devices () {
            var list = new Gee.ArrayList<AudioDevice> ();
            list.add_all (sinks.values);
            list.sort ((a, b) => {
                if (a.is_default != b.is_default) {
                    return a.is_default ? -1 : 1;
                }
                return strcmp (a.display_name.down (), b.display_name.down ());
            });
            return list;
        }

        public Gee.ArrayList<AppAudioStream> get_app_streams () {
            var list = new Gee.ArrayList<AppAudioStream> ();
            list.add_all (streams.values);
            list.sort ((a, b) => {
                if (a.corked != b.corked) {
                    return a.corked ? 1 : -1;
                }
                int cmp = strcmp (a.app_name.down (), b.app_name.down ());
                if (cmp != 0) {
                    return cmp;
                }
                return (a.index < b.index) ? -1 : ((a.index > b.index) ? 1 : 0);
            });
            return list;
        }

        public int get_active_stream_count () {
            return streams.size;
        }

        public void set_volume_fraction (double frac) {
            if (!ready || context == null) {
                return;
            }
            var dev = get_default_sink_device ();
            if (dev == null) {
                return;
            }
            double upper = get_effective_max_volume ();
            double clamped = frac.clamp (0.0, upper);
            var cvol = scale_cvolume (dev.cvolume, dev.channels, clamped);
            dev.cvolume = cvol;
            dev.volume = clamped;
            volume = clamped;

            if (muted && clamped > 0.005) {
                muted = false;
                dev.muted = false;
                context.set_sink_mute_by_index (dev.index, false);
            }
            context.set_sink_volume_by_index (dev.index, cvol);
            state_changed ();
        }

        public void step_volume (double delta) {
            if (!ready) {
                return;
            }
            double upper = get_effective_max_volume ();
            double next = ((muted ? 0.0 : volume) + delta).clamp (0.0, upper);
            set_volume_fraction (next);
        }

        public void toggle_mute () {
            if (!ready || context == null) {
                return;
            }
            var dev = get_default_sink_device ();
            if (dev == null) {
                return;
            }
            bool next_mute = !dev.muted;
            dev.muted = next_mute;
            muted = next_mute;
            context.set_sink_mute_by_index (dev.index, next_mute);
            state_changed ();
        }

        public void set_default_sink (string sink_name) {
            if (!ready || context == null || sink_name.length == 0) {
                return;
            }
            context.set_default_sink (sink_name);
        }

        public void set_input_volume_fraction (double frac) {
            if (!ready || context == null) {
                return;
            }
            var dev = get_default_source_device ();
            if (dev == null) {
                return;
            }
            double clamped = frac.clamp (0.0, 1.0);
            var cvol = scale_cvolume (dev.cvolume, dev.channels, clamped);
            dev.cvolume = cvol;
            dev.volume = clamped;
            input_volume = clamped;
            context.set_source_volume_by_index (dev.index, cvol);
            state_changed ();
        }

        public void toggle_input_mute () {
            if (!ready || context == null) {
                return;
            }
            var dev = get_default_source_device ();
            if (dev == null) {
                return;
            }
            bool next_mute = !dev.muted;
            dev.muted = next_mute;
            input_muted = next_mute;
            context.set_source_mute_by_index (dev.index, next_mute);
            state_changed ();
        }

        public void set_app_stream_volume (uint32 stream_index, double frac) {
            if (!ready || context == null) {
                return;
            }
            AppAudioStream? stream = streams[stream_index];
            if (stream == null) {
                return;
            }
            double clamped = frac.clamp (0.0, ABS_MAX_VOLUME);
            var cvol = scale_cvolume (stream.cvolume, stream.channels, clamped);
            stream.cvolume = cvol;
            stream.volume = clamped;
            context.set_sink_input_volume (stream.index, cvol);
        }

        public void set_app_stream_mute (uint32 stream_index, bool mute) {
            if (!ready || context == null) {
                return;
            }
            AppAudioStream? stream = streams[stream_index];
            if (stream == null) {
                return;
            }
            stream.muted = mute;
            context.set_sink_input_mute (stream.index, mute);
        }
    }
}
