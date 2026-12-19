/*
 * Copyright 2022, 2025 elementary, Inc. <https://elementary.io>
 * Copyright 2022 Corentin Noël <tintou@noel.tf>
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

public class Dock.Window : GLib.Object {
    public uint64 uid { get; construct set; }

    public string app_id { get; private set; default = ""; }
    public string app_name { get; private set; default = ""; }
    public string title { get; private set; default = ""; }
    public bool has_focus { get; private set; default = false; }
    public bool is_hidden { get; private set; default = false; }
    public bool on_all_workspaces { get; private set; default = false; }
    public int workspace_index { get; private set; default = 0; }
    public int64 time_appeared_on_workspace { get; private set; default = 0; }

    public GLib.Icon icon { get; private set; default = new GLib.ThemedIcon ("application-default-icon"); }

    public Window (uint64 uid) {
        Object (uid: uid);
    }

    public void update_properties (GLib.HashTable<string, Variant> properties) {
        if ("app-id" in properties && properties["app-id"].is_of_type (VariantType.STRING)) {
            app_id = properties["app-id"].get_string ();
        }

        if ("title" in properties && properties["title"].is_of_type (VariantType.STRING)) {
            title = properties["title"].get_string ();
        }

        if ("has-focus" in properties && properties["has-focus"].is_of_type (VariantType.BOOLEAN)) {
            has_focus = (bool) properties["has-focus"];
        }

        if ("is-hidden" in properties && properties["is-hidden"].is_of_type (VariantType.BOOLEAN)) {
            is_hidden = (bool) properties["is-hidden"];
        }

        if ("on-all-workspaces" in properties && properties["on-all-workspaces"].is_of_type (VariantType.BOOLEAN)) {
            on_all_workspaces = (bool) properties["on-all-workspaces"];
        }

        if ("workspace-index" in properties && properties["workspace-index"].is_of_type (VariantType.INT32)) {
            workspace_index = (int) properties["workspace-index"];
        }

        if ("time-appeared-on-workspace" in properties && properties["time-appeared-on-workspace"].is_of_type (VariantType.INT64)) {
            time_appeared_on_workspace = (int64) properties["time-appeared-on-workspace"];
        }

        string resolved_name = "";
        if (app_id != "") {
            var app_info = new GLib.DesktopAppInfo (app_id);
            if (app_info != null) {
                var icon = app_info.get_icon ();
                if (icon != null && Gtk.IconTheme.get_for_display (Gdk.Display.get_default ()).has_gicon (icon)) {
                    this.icon = icon;
                }
                resolved_name = app_info.get_display_name () ?? "";
            }
        }

        if (resolved_name == "" && "wm-class" in properties && properties["wm-class"].is_of_type (VariantType.STRING)) {
            resolved_name = properties["wm-class"].get_string ();
        }

        if (resolved_name == "") {
            resolved_name = title;
        }

        app_name = resolved_name;
    }
}
