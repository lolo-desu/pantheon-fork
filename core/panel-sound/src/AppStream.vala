/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

public class Sound.AppStream : GLib.Object {
    public signal void updated ();
    public signal void removed ();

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

    public AppStream (uint32 index) {
        Object (index: index);
    }
}
