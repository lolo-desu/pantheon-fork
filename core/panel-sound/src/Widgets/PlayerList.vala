/*
 * Copyright 2015-2020 elementary, Inc. (https://elementary.io)
 *           2014 Ikey Doherty <ikey.doherty@gmail.com>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

public class Sound.Widgets.PlayerList : Granite.Bin {
    public signal void close ();

    public Sound.Services.ObjectManager object_manager;

    private AppInfo? default_player;
    private PlayerRow? bluetooth_widget = null;
    private PlayerRow? default_widget = null;
    private HashTable<string, PlayerRow> ifaces;
    private HashTable<string, string> bus_owners;
    private HashTable<string, uint> pending_adds;
    private HashTable<string, uint> pending_destroys;
    private Services.DBusImpl? impl = null;

    private Gtk.ListBox listbox;

    construct {
        ifaces = new HashTable<string, PlayerRow> (str_hash, str_equal);
        bus_owners = new HashTable<string, string> (str_hash, str_equal);
        pending_adds = new HashTable<string, uint> (str_hash, str_equal);
        pending_destroys = new HashTable<string, uint> (str_hash, str_equal);

        listbox = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE
        };

        child = listbox;
        margin_bottom = 3;

        Idle.add (() => {
            setup_dbus ();
            return false;
        });

        object_manager = new Services.ObjectManager ();

        object_manager.media_player_added.connect ((media_player, name, icon) => {
            if (bluetooth_widget != null) {
                remove_from_listbox (bluetooth_widget);
                bluetooth_widget = null;
            }
            bluetooth_widget = new PlayerRow.bluetooth (media_player, name, icon);
            bluetooth_widget.close.connect (() => {
                close ();
            });

            append_to_listbox (bluetooth_widget, true);
        });

        object_manager.media_player_removed.connect ((media_player) => {
            debug ("Media player %s removed", media_player.name);
            if (bluetooth_widget != null) {
                remove_from_listbox (bluetooth_widget);
                bluetooth_widget = null;
            }
        });

        object_manager.media_player_status_changed.connect ((status, title, artist) => {
            if (bluetooth_widget != null) {
                bluetooth_widget.update_play (status, title, artist);
            }
            if (status == "playing" && default_widget != null && default_widget.client != null
                && default_widget.client.player.playback_status == "Playing") {
                try {
                    default_widget.client.player.play_pause ();
                } catch (Error e) {
                    critical (e.message);
                }
            }
        });
    }

    public override void dispose () {
        foreach (var tid in pending_adds.get_values ()) {
            if (tid != 0) {
                Source.remove (tid);
            }
        }
        pending_adds.remove_all ();

        foreach (var did in pending_destroys.get_values ()) {
            if (did != 0) {
                Source.remove (did);
            }
        }
        pending_destroys.remove_all ();

        foreach (var row in ifaces.get_values ()) {
            row.disconnect_client ();
        }
        ifaces.remove_all ();
        bus_owners.remove_all ();

        base.dispose ();
    }

    private void append_to_listbox (PlayerRow row, bool prepend = false) {
        var list_row = new Gtk.ListBoxRow () {
            child = row,
            activatable = false,
            selectable = false
        };
        row.bind_property ("visible", list_row, "visible", GLib.BindingFlags.SYNC_CREATE);

        if (prepend) {
            listbox.prepend (list_row);
        } else {
            listbox.append (list_row);
        }
    }

    private void remove_from_listbox (PlayerRow? row) {
        if (row == null) {
            return;
        }

        row.disconnect_client ();

        var parent = row.get_parent ();
        if (parent is Gtk.ListBoxRow && parent.get_parent () == listbox) {
            listbox.remove (parent);
        } else if (parent == listbox) {
            listbox.remove (row);
        }
    }

    private void cancel_pending_add (string name) {
        uint tid;
        if (pending_adds.lookup_extended (name, null, out tid)) {
            pending_adds.remove (name);
            if (tid != 0) {
                Source.remove (tid);
            }
        }
    }

    private void cancel_pending_destroy (string name) {
        uint did;
        if (pending_destroys.lookup_extended (name, null, out did)) {
            pending_destroys.remove (name);
            if (did != 0) {
                Source.remove (did);
            }
        }
    }

    public void update_default_player () {
        var new_player = AppInfo.get_default_for_type ("audio/x-vorbis+ogg", false);
        if (new_player != null && (default_player == null || new_player.get_id () != default_player.get_id ())) {
            default_player = new_player;

            if (default_widget != null) {
                remove_from_listbox (default_widget);
                default_widget = null;
            }

            default_widget = new PlayerRow.default (new_player);

            default_widget.close.connect (() => {
                close ();
            });

            if (ifaces.length != 0) {
                default_widget.visible = false;
            }

            append_to_listbox (default_widget, true);
        }
    }

    public void pause_all () {
        foreach (var cw in ifaces.get_values ()) {
            if (cw.client == null) {
                continue;
            }
            try {
                cw.client.player.pause ();
            } catch (Error e) {
                warning ("Could not pause: %s", e.message);
            }
        }
    }

    private bool is_duplicate_bus (string name, string owner) {
        if (ifaces.contains (name)) {
            return true;
        }

        if (owner != "") {
            foreach (string existing_owner in bus_owners.get_values ()) {
                if (existing_owner == owner) {
                    return true;
                }
            }
            // Different unique D-Bus owners are distinct player processes (no prefix collision e.g. instance12 vs instance123)
            return false;
        }

        // Fallback when owner lookup failed: match exact dot-separated sub-namespace only
        foreach (string existing_name in ifaces.get_keys ()) {
            if (existing_name.has_prefix (name + ".") || name.has_prefix (existing_name + ".")) {
                return true;
            }
        }

        return false;
    }

    private string resolve_owner (string name) {
        if (impl == null) {
            return "";
        }
        try {
            return impl.get_name_owner (name);
        } catch (Error e) {
            return "";
        }
    }

    /**
     * Add an interface handler/widget to known list and UI
     *
     * @param name DBUS name (object path)
     * @param iface The constructed MprisClient instance
     * @param owner Unique D-Bus owner name (e.g. ":1.200")
     */
    private void add_iface (string name, Services.MprisClient iface, string owner) {
        if (ifaces.contains (name)) {
            destroy_iface (name);
        }

        if ((default_player != null) && default_widget != null
            && (iface.player.desktop_entry == default_player.get_id ().replace (".desktop", ""))) {
            default_widget.mpris_name = name;
            default_widget.client = iface;
            ifaces.insert (name, default_widget);
            bus_owners.insert (name, owner);
            default_widget.visible = true;
        } else {
            if (default_widget != null && default_widget.mpris_name == "") {
                default_widget.visible = false;
            }

            PlayerRow widg = new PlayerRow (iface);
            widg.mpris_name = name;
            widg.close.connect (() => {
                close ();
            });

            append_to_listbox (widg, false);
            ifaces.insert (name, widg);
            bus_owners.insert (name, owner);
        }
    }

    /**
     * Destroy an interface handler and remove from UI
     *
     * @param name DBUS name to remove handler for
     */
    private void destroy_iface (string name) {
        cancel_pending_add (name);
        cancel_pending_destroy (name);

        if (default_widget != null && default_widget.mpris_name == name) {
            default_widget.client = null;
        } else {
            var widg = ifaces[name];
            if (widg != null) {
                remove_from_listbox (widg);
            }
        }

        ifaces.remove (name);
        bus_owners.remove (name);

        if (default_widget != null) {
            if (ifaces.length != 0 && default_widget.mpris_name == "") {
                default_widget.visible = false;
            } else {
                default_widget.visible = true;
            }
        }
    }

    /**
     * Do basic dbus initialisation
     */
    public void setup_dbus () {
        try {
            impl = Bus.get_proxy_sync (BusType.SESSION, "org.freedesktop.DBus", "/org/freedesktop/DBus");
            var names = impl.list_names ();

            /* Search for existing players (launched prior to our start) */
            foreach (var name in names) {
                if (name.has_prefix ("org.mpris.MediaPlayer2.")) {
                    var owner = resolve_owner (name);
                    if (!is_duplicate_bus (name, owner)) {
                        var iface = new_iface (name);
                        if (iface != null) {
                            add_iface (name, iface, owner);
                        }
                    }
                }
            }

            /* Also check for new mpris clients coming up while we're up */
            impl.name_owner_changed.connect ((n, o, ne) => {
                if (!n.has_prefix ("org.mpris.MediaPlayer2.")) {
                    return;
                }

                cancel_pending_add (n);
                cancel_pending_destroy (n);

                if (ne == "") {
                    var bus_name = n;
                    uint did = Idle.add (() => {
                        pending_destroys.remove (bus_name);
                        if (pending_adds.contains (bus_name)) {
                            return false;
                        }
                        destroy_iface (bus_name);
                        return false;
                    });
                    pending_destroys.insert (n, did);
                } else {
                    if (o != "") {
                        destroy_iface (n);
                    }

                    // Delay sync briefly so MPRIS D-Bus properties finish initializing
                    var bus_name = n;
                    uint tid = 0;
                    tid = Timeout.add (100, () => {
                        pending_adds.remove (bus_name);

                        if (impl == null) {
                            return false;
                        }

                        try {
                            if (!impl.name_has_owner (bus_name)) {
                                return false;
                            }
                        } catch (Error e) {
                            return false;
                        }

                        var owner = resolve_owner (bus_name);
                        if (is_duplicate_bus (bus_name, owner)) {
                            return false;
                        }

                        var iface = new_iface (bus_name);
                        if (iface != null) {
                            add_iface (bus_name, iface, owner);
                        }
                        return false;
                    });
                    pending_adds.insert (n, tid);
                }
            });
        } catch (Error e) {
            warning ("Failed to initialise dbus: %s", e.message);
        }
    }

    /**
     * Utility function, return a new iface instance, i.e. deal
     * with all the dbus cruft
     *
     * @param busname The busname to instaniate ifaces from
     * @return a new MprisClient, or null if errors occurred.
     */
    public Services.MprisClient? new_iface (string busname) {
        Services.PlayerIface? play = null;
        Services.MprisClient? cl = null;
        Services.DbusPropIface? prop = null;

        try {
            play = Bus.get_proxy_sync (BusType.SESSION, busname, "/org/mpris/MediaPlayer2");
        } catch (Error e) {
            message (e.message);
            return null;
        }
        try {
            prop = Bus.get_proxy_sync (BusType.SESSION, busname, "/org/mpris/MediaPlayer2");
        } catch (Error e) {
            message (e.message);
            return null;
        }
        cl = new Services.MprisClient (play, prop);

        return cl;
    }
}
