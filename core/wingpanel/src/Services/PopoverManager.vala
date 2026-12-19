/*
 * Copyright (c) 2011-2015 Ikey Doherty <ikey@solus-project.com>
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public
 * License as published by the Free Software Foundation; either
 * version 2 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * General Public License for more details.
 *
 * You should have received a copy of the GNU General Public
 * License along with this program; if not, write to the
 * Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
 * Boston, MA 02110-1301 USA.
 */

public class Wingpanel.Services.PopoverManager : Object {
    private const int64 GLIDE_DURATION_US = 200000;
    private const double ARROW_EDGE_MARGIN = 24.0;

    private class PopoverSettings : Object {
        public bool animation_enabled { get; private set; default = true; }

        private FileMonitor? config_dir_monitor = null;
        private string config_file_path = "";

        public PopoverSettings () {
            string config_dir = Path.build_filename (Environment.get_user_config_dir (), "pantheon-plus");
            config_file_path = Path.build_filename (config_dir, "settings.conf");
            DirUtils.create_with_parents (config_dir, 0755);

            reload ();

            try {
                var dir_file = File.new_for_path (config_dir);
                config_dir_monitor = dir_file.monitor_directory (FileMonitorFlags.WATCH_MOVES, null);
                config_dir_monitor.changed.connect ((file, other_file, event_type) => {
                    bool matches = (file != null && file.get_basename () == "settings.conf") ||
                                   (other_file != null && other_file.get_basename () == "settings.conf");
                    if (!matches) {
                        return;
                    }
                    if (event_type == FileMonitorEvent.CHANGED ||
                        event_type == FileMonitorEvent.CHANGES_DONE_HINT ||
                        event_type == FileMonitorEvent.CREATED ||
                        event_type == FileMonitorEvent.DELETED ||
                        event_type == FileMonitorEvent.MOVED_IN ||
                        event_type == FileMonitorEvent.RENAMED) {
                        reload ();
                    }
                });
            } catch (Error e) {
                debug ("wingpanel popover settings: failed to monitor %s: %s", config_dir, e.message);
            }
        }

        private void reload () {
            bool enabled = true;
            try {
                string contents = "";
                if (FileUtils.test (config_file_path, FileTest.IS_REGULAR) &&
                    FileUtils.get_contents (config_file_path, out contents)) {
                    foreach (var raw_line in contents.split ("\n")) {
                        string line = raw_line.strip ();
                        if (line == "" || line.has_prefix ("#") || line.has_prefix (";") || line.has_prefix ("[")) {
                            continue;
                        }
                        int eq = line.index_of_char ('=');
                        if (eq <= 0) {
                            continue;
                        }
                        string k = line.substring (0, eq).strip ();
                        string v = line.substring (eq + 1).strip ().down ();
                        if (k == "wingpanel_popover_animation") {
                            enabled = !(v == "false" || v == "0" || v == "no" || v == "off");
                        }
                    }
                }
            } catch (Error e) {
                debug ("wingpanel popover settings: failed to read settings.conf: %s", e.message);
            }
            animation_enabled = enabled;
        }
    }

    public bool indicator_open { get; private set; default = false; }

    private Gee.HashMap<string, Wingpanel.Widgets.IndicatorEntry> registered_indicators;
    private Wingpanel.Widgets.IndicatorPopover popover;
    private unowned Wingpanel.Widgets.Panel? panel = null;
    private PopoverSettings popover_settings;

    private uint glide_tick_id = 0;
    private int64 glide_start_us = 0;
    private double glide_from_x = 0.0;
    private double glide_to_x = 0.0;
    private double current_anchor_x = 0.0;
    private int last_applied_anchor_x = int.MIN;
    private int current_anchor_h = 32;

    private Wingpanel.Widgets.IndicatorEntry? _current_indicator = null;
    public Wingpanel.Widgets.IndicatorEntry? current_indicator {
        get {
            return _current_indicator;
        }

        set {
            if (value == null && _current_indicator == null) {
                return;
            }

            bool is_switch = false;
            Wingpanel.Widgets.IndicatorEntry? previous_indicator = _current_indicator;

            if (_current_indicator == null && value != null) { // First open
                if (value.indicator_widget == null) {
                    return;
                }
                indicator_open = true;
                _current_indicator = value;
            } else if (value == null && _current_indicator != null) { // Close requested
                indicator_open = false;
                update_has_tooltip (_current_indicator.display_widget, true);
                _current_indicator.base_indicator.closed ();
                _current_indicator = null;
            } else if (_current_indicator.base_indicator.code_name == value.base_indicator.code_name) { // Close due to toggle
                indicator_open = false;
                update_has_tooltip (_current_indicator.display_widget, true);
                _current_indicator.base_indicator.closed ();
                _current_indicator = null;
            } else { // Switch
                if (value.indicator_widget == null) {
                    return;
                }
                is_switch = true;
                update_has_tooltip (_current_indicator.display_widget, true);
                _current_indicator.base_indicator.closed ();
                _current_indicator = value;
            }

            bool animate = animations_enabled ();
            popover.set_animations_enabled (animate);

            if (_current_indicator != null) {
                popover.cancel_animations ();
                popover.name = _current_indicator.base_indicator.code_name + "/popover";
                update_has_tooltip (_current_indicator.display_widget, false);

                if (panel != null) {
                    var target_rect = compute_indicator_rect (_current_indicator);
                    double target_x = (double) target_rect.x;
                    current_anchor_h = target_rect.height;

                    ensure_panel_parent ();

                    if (is_switch && popover.get_mapped ()) {
                        int direction = 0;
                        if (target_x > current_anchor_x + 1.0) {
                            direction = 1;
                        } else if (target_x < current_anchor_x - 1.0) {
                            direction = -1;
                        }

                        popover.switch_content (_current_indicator.indicator_widget, direction, animate);
                        _current_indicator.base_indicator.opened ();

                        if (animate) {
                            animate_glide_to (target_x);
                        } else {
                            stop_glide ();
                            current_anchor_x = target_x;
                            apply_anchor_x (target_rect.x, true);
                        }
                    } else {
                        stop_glide ();
                        current_anchor_x = target_x;
                        last_applied_anchor_x = target_rect.x;
                        popover.set_pointing_to (target_rect);
                        popover.switch_content (_current_indicator.indicator_widget, 0, false);
                        _current_indicator.base_indicator.opened ();

                        if (!popover.get_mapped ()) {
                            if (animate) {
                                popover.begin_open_animation ();
                            }
                            popover.popup ();
                        } else {
                            popover.present ();
                        }
                    }
                } else {
                    // Fallback when panel is not attached
                    if (is_switch && popover.get_parent () != null) {
                        popover.unparent ();
                    }
                    popover.switch_content (_current_indicator.indicator_widget, 0, false);
                    popover.set_parent (_current_indicator);
                    _current_indicator.base_indicator.opened ();
                    popover.popup ();
                }
            } else {
                stop_glide ();
                if (previous_indicator != null && popover.get_parent () is Wingpanel.Widgets.IndicatorEntry) {
                    update_has_tooltip (((Wingpanel.Widgets.IndicatorEntry) popover.get_parent ()).display_widget, true);
                }
                if (animate && popover.get_mapped ()) {
                    popover.animate_popdown ();
                } else {
                    popover.popdown ();
                }
            }
        }
    }

    public PopoverManager () {
        registered_indicators = new Gee.HashMap<string, Wingpanel.Widgets.IndicatorEntry> ();
        popover_settings = new PopoverSettings ();

        popover = new Wingpanel.Widgets.IndicatorPopover ();
        popover.set_animations_enabled (animations_enabled ());

        popover.request_close.connect (() => {
            close ();
        });

        popover.closed.connect (() => {
            stop_glide ();
            popover.cancel_animations ();
            if (_current_indicator != null) {
                current_indicator = null;
            }
            popover.clear_content ();
            if (popover.get_parent () != null) {
                popover.unparent ();
            }
            last_applied_anchor_x = int.MIN;
        });
    }

    public void set_panel (Wingpanel.Widgets.Panel panel) {
        this.panel = panel;
    }

    private bool animations_enabled () {
        if (!popover_settings.animation_enabled) {
            return false;
        }
        var gtk_settings = Gtk.Settings.get_default ();
        if (gtk_settings != null && !gtk_settings.gtk_enable_animations) {
            return false;
        }
        return true;
    }

    private void ensure_panel_parent () {
        if (panel == null) {
            return;
        }
        if (popover.get_parent () != panel) {
            if (popover.get_parent () != null) {
                popover.unparent ();
            }
            popover.set_parent (panel);
        }
    }

    private Gdk.Rectangle compute_indicator_rect (Wingpanel.Widgets.IndicatorEntry entry) {
        int panel_w = panel != null ? panel.get_width () : 0;
        int panel_h = panel != null ? panel.get_height () : 32;
        if (panel_h <= 0) {
            panel_h = 32;
        }

        if (panel == null) {
            return Gdk.Rectangle () {
                x = 0,
                y = 0,
                width = entry.get_width (),
                height = panel_h
            };
        }

        Graphene.Rect bounds;
        if (!entry.compute_bounds (panel, out bounds)) {
            return Gdk.Rectangle () {
                x = panel_w / 2,
                y = 0,
                width = 1,
                height = panel_h
            };
        }

        double center_x = bounds.origin.x + bounds.size.width / 2.0;

        // Keep arrow base comfortably on the flat top edge of the popover so it
        // never collides with the rounded top corners at screen edges.
        if (panel_w > (int) (ARROW_EDGE_MARGIN * 2.0)) {
            center_x = center_x.clamp (ARROW_EDGE_MARGIN, (double) panel_w - ARROW_EDGE_MARGIN);
        }

        return Gdk.Rectangle () {
            x = (int) Math.round (center_x),
            y = 0,
            width = 1,
            height = panel_h
        };
    }

    private void animate_glide_to (double target_x) {
        if ((target_x - current_anchor_x).abs () < 0.5) {
            stop_glide ();
            current_anchor_x = target_x;
            apply_anchor_x ((int) Math.round (target_x), true);
            return;
        }

        glide_from_x = current_anchor_x;
        glide_to_x = target_x;
        glide_start_us = 0;

        if (glide_tick_id == 0) {
            glide_tick_id = popover.add_tick_callback ((widget, frame_clock) => {
                int64 now = frame_clock.get_frame_time ();
                if (glide_start_us == 0) {
                    glide_start_us = now;
                }

                double t = ((double) (now - glide_start_us)) / (double) GLIDE_DURATION_US;
                if (t >= 1.0) {
                    current_anchor_x = glide_to_x;
                    apply_anchor_x ((int) Math.round (glide_to_x), true);
                    glide_tick_id = 0;
                    return Source.REMOVE;
                }

                double inv = 1.0 - t.clamp (0.0, 1.0);
                double eased = 1.0 - (inv * inv * inv);
                current_anchor_x = glide_from_x + (glide_to_x - glide_from_x) * eased;
                apply_anchor_x ((int) Math.round (current_anchor_x), false);
                return Source.CONTINUE;
            });
        }
    }

    private void apply_anchor_x (int x, bool force) {
        if (!force && x == last_applied_anchor_x) {
            return;
        }
        last_applied_anchor_x = x;
        var rect = Gdk.Rectangle () {
            x = x,
            y = 0,
            width = 1,
            height = current_anchor_h > 0 ? current_anchor_h : 32
        };
        popover.set_pointing_to (rect);
        if (popover.get_mapped ()) {
            popover.present ();
        }
    }

    private void stop_glide () {
        if (glide_tick_id != 0) {
            popover.remove_tick_callback (glide_tick_id);
            glide_tick_id = 0;
        }
        glide_start_us = 0;
    }

    public void set_popover_visible (string code_name, bool visible) {
        if (registered_indicators.has_key (code_name)) {
            var new_indicator = registered_indicators.get (code_name);

            if (visible && (current_indicator == null || current_indicator.base_indicator.code_name != new_indicator.base_indicator.code_name)) {
                current_indicator = new_indicator;
            } else if (current_indicator != null && current_indicator.base_indicator.code_name == new_indicator.base_indicator.code_name && !visible) {
                current_indicator = null;
            }
        }
    }

    public void toggle_popover_visible (string code_name) {
        if (registered_indicators.has_key (code_name)) {
            current_indicator = registered_indicators.get (code_name);
        }
    }

    public bool get_visible (Wingpanel.Widgets.IndicatorEntry entry) {
        return current_indicator != null && current_indicator.base_indicator.code_name == entry.base_indicator.code_name;
    }

    private void update_has_tooltip (Gtk.Widget? display_widget, bool enable = true) {
        if (display_widget != null) {
            display_widget.has_tooltip = enable;
        }
    }

    public void close () {
        if (current_indicator != null) {
            current_indicator = null;
        }
    }

    public void unregister_indicator (Wingpanel.Widgets.IndicatorEntry? widg) {
        if (registered_indicators.has_key (widg.base_indicator.code_name)) {
            registered_indicators.unset (widg.base_indicator.code_name);
        }
    }

    public void register_indicator (Wingpanel.Widgets.IndicatorEntry? widg) {
        if (registered_indicators.has_key (widg.base_indicator.code_name)) {
            return;
        }

        registered_indicators.set (widg.base_indicator.code_name, widg);
    }
}
