/*
 * Copyright 2011-2020 elementary, Inc. (https://elementary.io)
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

public class Wingpanel.Widgets.IndicatorPopover : Gtk.Popover {
    private const uint SWITCH_DURATION_MS = 200;
    private const uint CLOSE_DURATION_MS = 115;

    /**
     * Clips its child cleanly while Gtk.Stack interpolates between differently-sized
     * indicator menus, preventing internal reflow jitter and GTK4 "Trying to measure
     * for width X, but it needs at least Y" warnings during size morphing.
     */
    private class PageSlot : Gtk.Widget {
        public Gtk.Widget? content { get; private set; default = null; }

        public PageSlot (Gtk.Widget child_widget) {
            overflow = Gtk.Overflow.HIDDEN;
            hexpand = false;
            vexpand = false;
            attach (child_widget);
        }

        private void attach (Gtk.Widget child_widget) {
            if (child_widget.get_parent () != null) {
                unowned var old_parent = child_widget.get_parent ();
                if (old_parent is PageSlot) {
                    ((PageSlot) old_parent).detach ();
                } else if (old_parent is Gtk.Stack) {
                    ((Gtk.Stack) old_parent).remove (child_widget);
                } else {
                    child_widget.unparent ();
                }
            }
            content = child_widget;
            content.set_parent (this);
        }

        public void detach () {
            if (content != null) {
                if (content.get_parent () == this) {
                    content.unparent ();
                }
                content = null;
            }
        }

        protected override void dispose () {
            detach ();
            base.dispose ();
        }

        protected override Gtk.SizeRequestMode get_request_mode () {
            if (content != null) {
                return content.get_request_mode ();
            }
            return Gtk.SizeRequestMode.CONSTANT_SIZE;
        }

        protected override void measure (
            Gtk.Orientation orientation,
            int for_size,
            out int minimum,
            out int natural,
            out int minimum_baseline,
            out int natural_baseline
        ) {
            minimum = 0;
            natural = 0;
            minimum_baseline = -1;
            natural_baseline = -1;

            if (content == null || !content.should_layout ()) {
                return;
            }

            int child_min = 0;
            int child_nat = 0;
            int child_min_base = -1;
            int child_nat_base = -1;

            if (orientation == Gtk.Orientation.HORIZONTAL) {
                content.measure (
                    Gtk.Orientation.HORIZONTAL,
                    -1,
                    out child_min,
                    out child_nat,
                    out child_min_base,
                    out child_nat_base
                );
                minimum = 0;
                natural = int.max (child_min, child_nat);
            } else {
                int eff_w = for_size;
                if (eff_w >= 0) {
                    int mw = 0, nw = 0, mb = -1, nb = -1;
                    content.measure (Gtk.Orientation.HORIZONTAL, -1, out mw, out nw, out mb, out nb);
                    eff_w = int.max (eff_w, mw);
                }
                content.measure (
                    Gtk.Orientation.VERTICAL,
                    eff_w,
                    out child_min,
                    out child_nat,
                    out child_min_base,
                    out child_nat_base
                );
                minimum = 0;
                natural = int.max (child_min, child_nat);
            }
        }

        protected override void size_allocate (int width, int height, int baseline) {
            if (content == null || !content.should_layout ()) {
                return;
            }

            int mw = 0, nw = 0, mb = -1, nb = -1;
            content.measure (Gtk.Orientation.HORIZONTAL, -1, out mw, out nw, out mb, out nb);
            int alloc_w = int.max (width, mw);

            int mh = 0, nh = 0;
            content.measure (Gtk.Orientation.VERTICAL, alloc_w, out mh, out nh, out mb, out nb);
            int alloc_h = int.max (height, mh);

            content.allocate (alloc_w, alloc_h, baseline, null);
        }
    }

    public signal void request_close ();

    private Gtk.Stack content_stack;
    private uint open_tick_id = 0;
    private int open_tick_count = 0;
    private uint close_timeout_id = 0;
    private bool animations_enabled = true;

    construct {
        width_request = 256;
        name = name + "/popover";
        position = Gtk.PositionType.BOTTOM;
        autohide = false;
        add_css_class ("wingpanel-popover");
        add_css_class ("animated");

        content_stack = new Gtk.Stack () {
            margin_top = 3,
            margin_bottom = 3,
            hhomogeneous = false,
            vhomogeneous = false,
            interpolate_size = true,
            transition_duration = SWITCH_DURATION_MS,
            transition_type = Gtk.StackTransitionType.NONE,
        };

        content_stack.notify["transition-running"].connect (() => {
            if (!content_stack.transition_running) {
                prune_inactive_children ();
            }
        });

        child = content_stack;

        var key_controller = new Gtk.EventControllerKey ();
        key_controller.key_pressed.connect ((keyval, keycode, state) => {
            if (keyval == Gdk.Key.Escape) {
                request_close ();
                return true;
            }
            return false;
        });
        ((Gtk.Widget) this).add_controller (key_controller);
    }

    public void set_animations_enabled (bool enabled) {
        animations_enabled = enabled;
        content_stack.transition_duration = enabled ? SWITCH_DURATION_MS : 0;
        if (enabled) {
            add_css_class ("animated");
        } else {
            remove_css_class ("animated");
            cancel_animations ();
        }
    }

    public void set_content (Gtk.Widget? content) {
        switch_content (content, 0, false);
    }

    public void switch_content (Gtk.Widget? content, int direction, bool animate) {
        if (content == null) {
            clear_content ();
            return;
        }

        // Reuse existing PageSlot if this widget is already in the stack (e.g. rapid back-and-forth)
        PageSlot? target_slot = find_slot_for (content);
        if (target_slot != null && content_stack.visible_child == target_slot) {
            return;
        }

        if (target_slot == null) {
            target_slot = new PageSlot (content);
            content_stack.add_child (target_slot);
        }

        bool use_transition = animate &&
                              animations_enabled &&
                              content_stack.visible_child != null &&
                              get_mapped ();

        if (!use_transition) {
            content_stack.transition_type = Gtk.StackTransitionType.NONE;
            content_stack.set_visible_child (target_slot);
            prune_inactive_children ();
            return;
        }

        if (direction > 0) {
            content_stack.transition_type = Gtk.StackTransitionType.SLIDE_LEFT;
        } else if (direction < 0) {
            content_stack.transition_type = Gtk.StackTransitionType.SLIDE_RIGHT;
        } else {
            content_stack.transition_type = Gtk.StackTransitionType.CROSSFADE;
        }

        content_stack.set_visible_child (target_slot);
    }

    public void begin_open_animation () {
        cancel_animations ();
        if (!animations_enabled) {
            return;
        }

        add_css_class ("opening");
        open_tick_count = 0;
        open_tick_id = add_tick_callback ((widget, frame_clock) => {
            open_tick_count++;
            if (open_tick_count < 2) {
                return Source.CONTINUE;
            }
            remove_css_class ("opening");
            open_tick_id = 0;
            return Source.REMOVE;
        });
    }

    public void animate_popdown () {
        if (open_tick_id != 0) {
            remove_tick_callback (open_tick_id);
            open_tick_id = 0;
        }
        remove_css_class ("opening");

        if (!animations_enabled || !get_mapped ()) {
            remove_css_class ("closing");
            popdown ();
            return;
        }

        if (close_timeout_id != 0) {
            return;
        }

        add_css_class ("closing");
        close_timeout_id = Timeout.add (CLOSE_DURATION_MS, () => {
            close_timeout_id = 0;
            remove_css_class ("closing");
            popdown ();
            return Source.REMOVE;
        });
    }

    public void cancel_animations () {
        if (open_tick_id != 0) {
            remove_tick_callback (open_tick_id);
            open_tick_id = 0;
        }
        if (close_timeout_id != 0) {
            Source.remove (close_timeout_id);
            close_timeout_id = 0;
        }
        remove_css_class ("opening");
        remove_css_class ("closing");
    }

    public void clear_content () {
        var child_widget = content_stack.get_first_child ();
        while (child_widget != null) {
            var next = child_widget.get_next_sibling ();
            if (child_widget is PageSlot) {
                ((PageSlot) child_widget).detach ();
            }
            content_stack.remove (child_widget);
            child_widget = next;
        }
    }

    private PageSlot? find_slot_for (Gtk.Widget content) {
        var child_widget = content_stack.get_first_child ();
        while (child_widget != null) {
            if (child_widget is PageSlot && ((PageSlot) child_widget).content == content) {
                return (PageSlot) child_widget;
            }
            child_widget = child_widget.get_next_sibling ();
        }
        return null;
    }

    private void prune_inactive_children () {
        var active = content_stack.visible_child;
        var child_widget = content_stack.get_first_child ();
        while (child_widget != null) {
            var next = child_widget.get_next_sibling ();
            if (child_widget != active) {
                if (child_widget is PageSlot) {
                    ((PageSlot) child_widget).detach ();
                }
                content_stack.remove (child_widget);
            }
            child_widget = next;
        }
    }
}
