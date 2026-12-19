/*
 * Copyright (C) 2026 Milo / Pantheon Plus
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace PantheonLauncher {

    public enum IconKind {
        NONE,
        NAME,
        MIME
    }

    public class IconSource : GLib.Object {
        public IconKind kind { get; set; default = IconKind.NONE; }
        public string value { get; set; default = ""; }

        public IconSource.from_name (string name) {
            kind = IconKind.NAME;
            value = name;
        }

        public IconSource.from_mime (string mime) {
            kind = IconKind.MIME;
            value = mime;
        }
    }

    public class SearchItem : GLib.Object {
        public uint id { get; set; default = 0; }
        public string name { get; set; default = ""; }
        public string description { get; set; default = ""; }
        public IconSource? icon { get; set; default = null; }
        public IconSource? category_icon { get; set; default = null; }
        public bool is_window { get; set; default = false; }
        public uint32 window_gen { get; set; default = 0; }
        public uint32 window_id { get; set; default = 0; }
        public bool is_notice { get; set; default = false; }
    }

    public class ContextOption : GLib.Object {
        public uint id { get; set; default = 0; }
        public string name { get; set; default = ""; }

        public ContextOption (uint id, string name) {
            this.id = id;
            this.name = name;
        }
    }

    public class DesktopEntryRequest : GLib.Object {
        public string path { get; set; default = ""; }
        public string gpu_preference { get; set; default = "Default"; }
        public string? action_name { get; set; default = null; }
    }
}
