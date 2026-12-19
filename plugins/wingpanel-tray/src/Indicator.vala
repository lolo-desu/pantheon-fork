/*
 * Pantheon 8 Wingpanel StatusNotifierItem (SNI / AppIndicator) Tray Plugin
 * SPDX-License-Identifier: MIT
 */

namespace Tray {
    public class HostIndicator : Wingpanel.Indicator {
        private Gtk.Box? placeholder = null;
        private Watcher? watcher = null;

        public HostIndicator () {
            Object (code_name: "ayatana-tray-host");
        }

        construct {
            // Host indicator itself stays hidden; each registered SNI app gets
            // its own Wingpanel.Indicator ("ayatana-<id>") with native popover & hover.
            visible = false;

            Idle.add (() => {
                PanelStyleManager.get_default ();
                watcher = new Watcher ();
                watcher.start ();
                return Source.REMOVE;
            });
        }

        public override Gtk.Widget get_display_widget () {
            if (placeholder == null) {
                placeholder = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            }
            return placeholder;
        }

        public override Gtk.Widget? get_widget () {
            return null;
        }

        public override void opened () {
        }

        public override void closed () {
        }
    }
}

#if WINGPANEL_9_SERVER_TYPE
public Wingpanel.Indicator? get_indicator (Module module, Wingpanel.ServerType server_type) {
    if (server_type != Wingpanel.ServerType.SESSION) {
        return null;
    }

    return new Tray.HostIndicator ();
}
#else
public Wingpanel.Indicator? get_indicator (Module module, Wingpanel.IndicatorManager.ServerType server_type) {
    if (server_type != Wingpanel.IndicatorManager.ServerType.SESSION) {
        return null;
    }

    return new Tray.HostIndicator ();
}
#endif
