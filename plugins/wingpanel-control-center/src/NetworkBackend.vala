/*
 * NetworkBackend.vala — Pure asynchronous libnm (NetworkManager) backend (0 nmcli blocking)
 * Monitors physical Ethernet & Wi-Fi devices (skipping lo, Meta TUN, virtual bridges),
 * deduplicated Wi-Fi access points, async scan, connect/disconnect, and WPA-PSK password entry.
 * SPDX-License-Identifier: MIT
 */

namespace PantheonControlCenter {

    public enum NetworkPrimaryType {
        DISCONNECTED,
        ETHERNET,
        WIFI,
        CONNECTING
    }

    public class WifiNetwork : GLib.Object {
        public string ssid { get; set; default = ""; }
        public uint8 strength { get; set; default = 0; }
        public bool secured { get; set; default = false; }
        public bool is_enterprise { get; set; default = false; }
        public bool is_saved { get; set; default = false; }
        public bool is_active { get; set; default = false; }
        public bool is_connecting { get; set; default = false; }
        public string ap_path { get; set; default = ""; }
        public NM.AccessPoint? ap { get; set; default = null; }
        public NM.RemoteConnection? saved_connection { get; set; default = null; }
    }

    public class NetworkBackend : GLib.Object {
        public signal void state_changed ();
        public signal void networks_changed ();
        public signal void error_occurred (string message);

        public bool ready { get; private set; default = false; }
        public NetworkPrimaryType primary_type { get; private set; default = NetworkPrimaryType.DISCONNECTED; }

        public bool has_ethernet { get; private set; default = false; }
        public bool ethernet_connected { get; private set; default = false; }
        public bool ethernet_connecting { get; private set; default = false; }
        public string ethernet_iface { get; private set; default = ""; }
        public string ethernet_name { get; private set; default = "有线网络"; }

        public bool has_wifi { get; private set; default = false; }
        public bool wifi_enabled { get; private set; default = false; }
        public bool wifi_connected { get; private set; default = false; }
        public bool wifi_connecting { get; private set; default = false; }
        public bool wifi_scanning { get; private set; default = false; }
        public string wifi_ssid { get; private set; default = ""; }
        public int wifi_strength { get; private set; default = 0; }

        public string primary_title { get; private set; default = "未连接"; }
        public string primary_subtitle { get; private set; default = "正在初始化网络…"; }

        private NM.Client? client = null;
        private NM.DeviceEthernet? eth_dev = null;
        private NM.DeviceWifi? wifi_dev = null;

        private Gee.ArrayList<WifiNetwork> cached_networks;
        private uint scan_anim_timer_id = 0;
        private uint refresh_idle_id = 0;
        private bool disposed = false;

        public NetworkBackend () {
            cached_networks = new Gee.ArrayList<WifiNetwork> ();
            init_nm_async.begin ();
        }

        public override void dispose () {
            disposed = true;
            if (scan_anim_timer_id != 0) {
                Source.remove (scan_anim_timer_id);
                scan_anim_timer_id = 0;
            }
            if (refresh_idle_id != 0) {
                Source.remove (refresh_idle_id);
                refresh_idle_id = 0;
            }
            base.dispose ();
        }

        private async void init_nm_async () {
            try {
                client = yield new NM.Client.@async (null);
                if (disposed || client == null) {
                    return;
                }
                ready = true;
                client.notify["wireless-enabled"].connect (() => schedule_refresh ());
                client.device_added.connect (() => {
                    bind_devices ();
                    schedule_refresh ();
                });
                client.device_removed.connect (() => {
                    bind_devices ();
                    schedule_refresh ();
                });
                client.connection_added.connect (() => schedule_refresh ());
                client.connection_removed.connect (() => schedule_refresh ());
                client.active_connection_added.connect (() => schedule_refresh ());
                client.active_connection_removed.connect (() => schedule_refresh ());

                bind_devices ();
                refresh_state ();
            } catch (Error e) {
                warning ("wingpanel-control-center: NM.Client init failed: %s", e.message);
                primary_title = "网络不可用";
                primary_subtitle = "NetworkManager 未就绪";
                state_changed ();
            }
        }

        private static bool is_ignored_iface (string? iface) {
            if (iface == null || iface.length == 0) {
                return true;
            }
            string low = iface.down ();
            if (low == "lo" || low == "meta" || low == "uu" ||
                low.has_prefix ("tun") || low.has_prefix ("tap") ||
                low.has_prefix ("wg") || low.has_prefix ("docker") ||
                low.has_prefix ("veth") || low.has_prefix ("virbr") ||
                low.has_prefix ("br-") || low.has_prefix ("tailscale") ||
                low.has_prefix ("zt") || low.has_prefix ("p2p-")) {
                return true;
            }
            return false;
        }

        private static bool is_connecting_state (NM.DeviceState st) {
            return st == NM.DeviceState.PREPARE ||
                   st == NM.DeviceState.CONFIG ||
                   st == NM.DeviceState.NEED_AUTH ||
                   st == NM.DeviceState.IP_CONFIG ||
                   st == NM.DeviceState.IP_CHECK ||
                   st == NM.DeviceState.SECONDARIES;
        }

        private void bind_devices () {
            if (client == null) {
                return;
            }

            NM.DeviceEthernet? best_eth = null;
            NM.DeviceWifi? best_wifi = null;

            unowned var devices = client.get_devices ();
            for (uint i = 0; i < devices.length; i++) {
                var dev = devices[i];
                if (dev == null || is_ignored_iface (dev.get_iface ())) {
                    continue;
                }
                if (dev is NM.DeviceEthernet && dev.get_device_type () == NM.DeviceType.ETHERNET) {
                    if (best_eth == null || dev.get_state () == NM.DeviceState.ACTIVATED) {
                        best_eth = (NM.DeviceEthernet) dev;
                    }
                } else if (dev is NM.DeviceWifi) {
                    if (best_wifi == null || dev.get_state () == NM.DeviceState.ACTIVATED) {
                        best_wifi = (NM.DeviceWifi) dev;
                    }
                }
            }

            if (eth_dev != best_eth) {
                eth_dev = best_eth;
                if (eth_dev != null) {
                    eth_dev.state_changed.connect (() => schedule_refresh ());
                    eth_dev.notify["active-connection"].connect (() => schedule_refresh ());
                }
            }

            if (wifi_dev != best_wifi) {
                wifi_dev = best_wifi;
                if (wifi_dev != null) {
                    wifi_dev.state_changed.connect (() => schedule_refresh ());
                    wifi_dev.notify["active-connection"].connect (() => schedule_refresh ());
                    wifi_dev.notify["active-access-point"].connect (() => schedule_refresh ());
                    wifi_dev.access_point_added.connect (() => schedule_refresh ());
                    wifi_dev.access_point_removed.connect (() => schedule_refresh ());
                }
            }
        }

        private void schedule_refresh () {
            if (disposed || refresh_idle_id != 0) {
                return;
            }
            refresh_idle_id = Idle.add (() => {
                refresh_idle_id = 0;
                if (!disposed) {
                    refresh_state ();
                }
                return Source.REMOVE;
            });
        }

        private void refresh_state () {
            if (client == null) {
                return;
            }

            // Ethernet
            has_ethernet = (eth_dev != null);
            ethernet_connected = false;
            ethernet_connecting = false;
            ethernet_iface = "";
            ethernet_name = "有线网络";

            if (eth_dev != null) {
                ethernet_iface = eth_dev.get_iface () ?? "";
                var st = eth_dev.get_state ();
                ethernet_connected = (st == NM.DeviceState.ACTIVATED);
                ethernet_connecting = is_connecting_state (st);
                var ac = eth_dev.get_active_connection ();
                if (ac != null) {
                    string? cid = ac.get_id ();
                    if (cid != null && cid.strip ().length > 0) {
                        ethernet_name = cid.strip ();
                    }
                }
            }

            // Wi-Fi
            has_wifi = (wifi_dev != null);
            wifi_enabled = has_wifi && client.wireless_enabled;
            wifi_connected = false;
            wifi_connecting = false;
            wifi_ssid = "";
            wifi_strength = 0;

            if (wifi_dev != null) {
                var st = wifi_dev.get_state ();
                wifi_connected = (st == NM.DeviceState.ACTIVATED);
                wifi_connecting = is_connecting_state (st);
                var active_ap = wifi_dev.get_active_access_point ();
                if (active_ap != null) {
                    unowned GLib.Bytes? ssid_bytes = active_ap.get_ssid ();
                    if (ssid_bytes != null && ssid_bytes.get_size () > 0) {
                        wifi_ssid = NM.Utils.ssid_to_utf8 (ssid_bytes.get_data ());
                    }
                    wifi_strength = (int) active_ap.get_strength ();
                } else if (wifi_connected || wifi_connecting) {
                    var ac = wifi_dev.get_active_connection ();
                    if (ac != null && ac.get_id () != null) {
                        wifi_ssid = ac.get_id ();
                    }
                }
            }

            // Primary summary & icon state
            if (ethernet_connecting || wifi_connecting) {
                primary_type = NetworkPrimaryType.CONNECTING;
                if (wifi_connecting && wifi_ssid.length > 0) {
                    primary_title = wifi_ssid;
                    primary_subtitle = "正在连接 Wi-Fi…";
                } else if (ethernet_connecting) {
                    primary_title = ethernet_name;
                    primary_subtitle = "正在连接有线网络…";
                } else {
                    primary_title = "正在连接…";
                    primary_subtitle = "网络协商中";
                }
            } else if (ethernet_connected) {
                primary_type = NetworkPrimaryType.ETHERNET;
                primary_title = ethernet_name;
                if (wifi_connected && wifi_ssid.length > 0) {
                    primary_subtitle = "有线已连接 · Wi-Fi: %s".printf (wifi_ssid);
                } else if (has_wifi && wifi_enabled) {
                    primary_subtitle = "有线已连接 · Wi-Fi 待机";
                } else if (has_wifi) {
                    primary_subtitle = "有线已连接 · Wi-Fi 已关闭";
                } else {
                    primary_subtitle = "有线已连接";
                }
            } else if (wifi_connected) {
                primary_type = NetworkPrimaryType.WIFI;
                primary_title = wifi_ssid.length > 0 ? wifi_ssid : "Wi-Fi";
                primary_subtitle = "Wi-Fi 已连接 · 信号 %d%%".printf (wifi_strength);
            } else {
                primary_type = NetworkPrimaryType.DISCONNECTED;
                primary_title = "未连接";
                if (has_wifi && wifi_enabled) {
                    primary_subtitle = "Wi-Fi 已开启 · 未连接";
                } else if (has_wifi) {
                    primary_subtitle = "Wi-Fi 已关闭";
                } else {
                    primary_subtitle = "无网络连接";
                }
            }

            rebuild_wifi_list ();
            state_changed ();
            networks_changed ();
        }

        private NM.RemoteConnection? find_saved_wifi_connection (string ssid) {
            if (client == null || ssid.length == 0) {
                return null;
            }
            unowned var conns = client.get_connections ();
            for (uint i = 0; i < conns.length; i++) {
                var conn = conns[i];
                var s_wifi = conn.get_setting_wireless ();
                if (s_wifi == null) {
                    continue;
                }
                GLib.Bytes? c_ssid = s_wifi.ssid;
                if (c_ssid != null && c_ssid.get_size () > 0) {
                    string name = NM.Utils.ssid_to_utf8 (c_ssid.get_data ());
                    if (name == ssid) {
                        return conn;
                    }
                }
            }
            return null;
        }

        private void rebuild_wifi_list () {
            cached_networks.clear ();
            if (client == null || wifi_dev == null || !wifi_enabled) {
                return;
            }

            string active_ssid = "";
            var active_ap = wifi_dev.get_active_access_point ();
            if (active_ap != null) {
                unowned GLib.Bytes? sb = active_ap.get_ssid ();
                if (sb != null && sb.get_size () > 0) {
                    active_ssid = NM.Utils.ssid_to_utf8 (sb.get_data ());
                }
            }
            string connecting_ssid = "";
            if (wifi_connecting) {
                var ac = wifi_dev.get_active_connection ();
                if (ac != null && ac.get_id () != null) {
                    connecting_ssid = ac.get_id ();
                }
            }

            var by_ssid = new Gee.HashMap<string, WifiNetwork> ();
            unowned var aps = wifi_dev.get_access_points ();
            for (uint i = 0; i < aps.length; i++) {
                var ap = aps[i];
                if (ap == null) {
                    continue;
                }
                unowned GLib.Bytes? ssid_bytes = ap.get_ssid ();
                if (ssid_bytes == null || ssid_bytes.get_size () == 0) {
                    continue;
                }
                string ssid = NM.Utils.ssid_to_utf8 (ssid_bytes.get_data ()).strip ();
                if (ssid.length == 0) {
                    continue;
                }

                uint8 strength = ap.get_strength ();
                var flags = ap.get_flags ();
                var wpa = ap.get_wpa_flags ();
                var rsn = ap.get_rsn_flags ();
                bool secured = (flags & NM.80211ApFlags.PRIVACY) != 0 ||
                               wpa != NM.80211ApSecurityFlags.NONE ||
                               rsn != NM.80211ApSecurityFlags.NONE;
                bool enterprise = (wpa & NM.80211ApSecurityFlags.KEY_MGMT_802_1X) != 0 ||
                                  (rsn & NM.80211ApSecurityFlags.KEY_MGMT_802_1X) != 0;

                WifiNetwork? existing = by_ssid[ssid];
                if (existing == null || strength > existing.strength) {
                    var item = existing ?? new WifiNetwork ();
                    item.ssid = ssid;
                    item.strength = strength;
                    item.secured = secured;
                    item.is_enterprise = enterprise;
                    item.ap = ap;
                    item.ap_path = ap.get_path () ?? "";
                    item.is_active = wifi_connected && (ssid == active_ssid);
                    item.is_connecting = wifi_connecting && (ssid == active_ssid || ssid == connecting_ssid);
                    var saved = find_saved_wifi_connection (ssid);
                    item.saved_connection = saved;
                    item.is_saved = (saved != null);
                    by_ssid[ssid] = item;
                }
            }

            cached_networks.add_all (by_ssid.values);
            cached_networks.sort ((a, b) => {
                if (a.is_active != b.is_active) {
                    return a.is_active ? -1 : 1;
                }
                if (a.is_connecting != b.is_connecting) {
                    return a.is_connecting ? -1 : 1;
                }
                if (a.is_saved != b.is_saved) {
                    return a.is_saved ? -1 : 1;
                }
                if (a.strength != b.strength) {
                    return (a.strength > b.strength) ? -1 : 1;
                }
                return strcmp (a.ssid.down (), b.ssid.down ());
            });
        }

        public Gee.ArrayList<WifiNetwork> get_wifi_networks () {
            var copy = new Gee.ArrayList<WifiNetwork> ();
            copy.add_all (cached_networks);
            return copy;
        }

        public void apply_wifi_enabled (bool enabled) {
            if (client == null || !has_wifi) {
                return;
            }
            if (client.wireless_enabled == enabled) {
                return;
            }
            client.wireless_enabled = enabled;
            wifi_enabled = enabled;
            state_changed ();
        }

        public void request_wifi_scan () {
            if (wifi_dev == null || !wifi_enabled) {
                return;
            }
            wifi_scanning = true;
            state_changed ();

            wifi_dev.request_scan_async.begin (null, (obj, res) => {
                try {
                    wifi_dev.request_scan_async.end (res);
                } catch (Error e) {
                    // Throttled scans return harmless error; ignore
                }
                if (disposed) {
                    return;
                }
                if (scan_anim_timer_id != 0) {
                    Source.remove (scan_anim_timer_id);
                }
                scan_anim_timer_id = Timeout.add (900, () => {
                    scan_anim_timer_id = 0;
                    wifi_scanning = false;
                    if (!disposed) {
                        refresh_state ();
                    }
                    return Source.REMOVE;
                });
            });
        }

        public void connect_wifi (WifiNetwork net, string? password = null) {
            if (client == null || wifi_dev == null) {
                return;
            }
            if (net.is_saved && net.saved_connection != null && (password == null || password.length == 0)) {
                client.activate_connection_async.begin (
                    net.saved_connection,
                    wifi_dev,
                    net.ap_path.length > 0 ? net.ap_path : null,
                    null,
                    (obj, res) => {
                        try {
                            client.activate_connection_async.end (res);
                        } catch (Error e) {
                            error_occurred ("连接 %s 失败：%s".printf (net.ssid, e.message));
                        }
                        if (!disposed) {
                            schedule_refresh ();
                        }
                    }
                );
                return;
            }

            var conn = NM.SimpleConnection.@new ();
            var s_con = new NM.SettingConnection ();
            s_con.id = net.ssid;
            s_con.uuid = NM.Utils.uuid_generate ();
            s_con.type = "802-11-wireless";
            conn.add_setting (s_con);

            var s_wifi = new NM.SettingWireless ();
            if (net.ap != null && net.ap.get_ssid () != null) {
                s_wifi.ssid = net.ap.get_ssid ();
            } else {
                s_wifi.ssid = new GLib.Bytes (net.ssid.data);
            }
            s_wifi.mode = "infrastructure";
            conn.add_setting (s_wifi);

            if (net.secured && password != null && password.length > 0) {
                var s_sec = new NM.SettingWirelessSecurity ();
                s_sec.key_mgmt = "wpa-psk";
                s_sec.psk = password;
                conn.add_setting (s_sec);
            }

            client.add_and_activate_connection_async.begin (
                conn,
                wifi_dev,
                net.ap_path.length > 0 ? net.ap_path : null,
                null,
                (obj, res) => {
                    try {
                        client.add_and_activate_connection_async.end (res);
                    } catch (Error e) {
                        error_occurred ("连接 %s 失败：%s".printf (net.ssid, e.message));
                    }
                    if (!disposed) {
                        schedule_refresh ();
                    }
                }
            );
        }

        public void disconnect_wifi () {
            if (client == null || wifi_dev == null) {
                return;
            }
            var ac = wifi_dev.get_active_connection ();
            if (ac != null) {
                client.deactivate_connection_async.begin (ac, null, (obj, res) => {
                    try {
                        client.deactivate_connection_async.end (res);
                    } catch (Error e) {
                        error_occurred ("断开 Wi-Fi 失败：%s".printf (e.message));
                    }
                    if (!disposed) {
                        schedule_refresh ();
                    }
                });
            } else {
                wifi_dev.disconnect_async.begin (null, (obj, res) => {
                    try {
                        wifi_dev.disconnect_async.end (res);
                    } catch (Error e) {
                        // ignore
                    }
                    if (!disposed) {
                        schedule_refresh ();
                    }
                });
            }
        }

        public void toggle_ethernet () {
            if (client == null || eth_dev == null) {
                return;
            }
            var ac = eth_dev.get_active_connection ();
            if (ac != null && (ethernet_connected || ethernet_connecting)) {
                client.deactivate_connection_async.begin (ac, null, (obj, res) => {
                    try {
                        client.deactivate_connection_async.end (res);
                    } catch (Error e) {
                        error_occurred ("断开有线失败：%s".printf (e.message));
                    }
                    if (!disposed) {
                        schedule_refresh ();
                    }
                });
                return;
            }

            // Reconnect using a matching saved ethernet connection if present
            NM.RemoteConnection? saved_eth = null;
            unowned var conns = client.get_connections ();
            for (uint i = 0; i < conns.length; i++) {
                var c = conns[i];
                if (c.get_setting_wired () != null) {
                    string? iface_name = c.get_interface_name ();
                    if (iface_name == null || iface_name == "" || iface_name == eth_dev.get_iface ()) {
                        saved_eth = c;
                        break;
                    }
                }
            }

            if (saved_eth != null) {
                client.activate_connection_async.begin (saved_eth, eth_dev, null, null, (obj, res) => {
                    try {
                        client.activate_connection_async.end (res);
                    } catch (Error e) {
                        error_occurred ("连接有线失败：%s".printf (e.message));
                    }
                    if (!disposed) {
                        schedule_refresh ();
                    }
                });
            } else {
                client.add_and_activate_connection_async.begin (null, eth_dev, null, null, (obj, res) => {
                    try {
                        client.add_and_activate_connection_async.end (res);
                    } catch (Error e) {
                        error_occurred ("连接有线失败：%s".printf (e.message));
                    }
                    if (!disposed) {
                        schedule_refresh ();
                    }
                });
            }
        }
    }
}
