/*
 * SPDX-License-Identifier: GPL-3.0
 *
 * Zero-delay DnD gesture source for Pantheon Dock.
 *
 * GTK 4.24 introduced a hardcoded 100ms hold timer inside Gtk.DragSource that
 * silently drops all pointer motion during the first 100ms after button press,
 * forcing users to press-and-hold Dock icons before dragging. This helper wraps
 * public Gtk.GestureDrag + Gdk.Drag.begin() + Gtk.DragIcon APIs to begin native
 * Wayland/X11 DnD on the very first motion crossing a crisp 4px threshold with
 * 0ms hold delay.
 */

[CCode (cname = "gtk_drag_icon_get_for_drag", cheader_filename = "gtk/gtk.h")]
private extern unowned Gtk.Widget? pantheon_dock_gtk_drag_icon_get_for_drag (Gdk.Drag drag);

public class Dock.ImmediateDragSource : GLib.Object {
    public delegate bool DragStartValidator (double offset_x, double offset_y, Gdk.ModifierType start_modifiers);

    public const double DEFAULT_DRAG_THRESHOLD = 10.0;

    public Gdk.DragAction actions { get; set; default = Gdk.DragAction.MOVE | Gdk.DragAction.COPY; }
    public double threshold { get; set; default = DEFAULT_DRAG_THRESHOLD; }
    public Gtk.GestureDrag gesture { get; private set; }
    public Gdk.ModifierType start_modifiers { get; private set; default = 0; }

    public signal Gdk.ContentProvider? prepare (double x, double y);
    public signal void drag_begin (Gdk.Drag drag);
    public signal bool drag_cancel (Gdk.Drag drag, Gdk.DragCancelReason reason);
    public signal void drag_end (Gdk.Drag drag, bool delete_data);

    private unowned Gtk.Widget? attached_widget = null;
    private DragStartValidator? start_validator = null;
    private Gdk.Drag? active_drag = null;
    private Gdk.Paintable? icon_paintable = null;
    private int icon_hot_x = 0;
    private int icon_hot_y = 0;
    private double start_x = 0.0;
    private double start_y = 0.0;
    private bool start_valid = false;
    private ulong drag_cancel_id = 0;
    private ulong drag_finished_id = 0;

    construct {
        gesture = new Gtk.GestureDrag ();
        gesture.drag_begin.connect (on_gesture_begin);
        gesture.drag_update.connect (on_gesture_update);
        gesture.drag_end.connect (on_gesture_end);
        gesture.cancel.connect (on_gesture_cancel);
    }

    ~ImmediateDragSource () {
        disconnect_drag_signals ();
        active_drag = null;
        icon_paintable = null;
        attached_widget = null;
    }

    public void attach_to (Gtk.Widget widget) {
        attached_widget = widget;
        widget.add_controller (gesture);
    }

    public void set_start_validator (owned DragStartValidator? validator) {
        start_validator = (owned) validator;
    }

    public unowned Gdk.Drag? get_drag () {
        return active_drag;
    }

    public void set_icon (Gdk.Paintable? paintable, int hot_x, int hot_y) {
        icon_paintable = paintable;
        icon_hot_x = hot_x;
        icon_hot_y = hot_y;

        if (active_drag != null && paintable != null) {
            Gtk.DragIcon.set_from_paintable (active_drag, paintable, hot_x, hot_y);
        }
    }

    public void cancel_drag () {
        if (active_drag == null) {
            return;
        }

        var drag = active_drag;
        disconnect_drag_signals ();
        active_drag = null;
        icon_paintable = null;

        bool handled = drag_cancel (drag, Gdk.DragCancelReason.USER_CANCELLED);
        drag_end (drag, false);
        drag.drop_done (handled);
    }

    private void disconnect_drag_signals () {
        if (active_drag == null) {
            drag_cancel_id = 0;
            drag_finished_id = 0;
            return;
        }

        if (drag_cancel_id != 0) {
            if (SignalHandler.is_connected (active_drag, drag_cancel_id)) {
                SignalHandler.disconnect (active_drag, drag_cancel_id);
            }
            drag_cancel_id = 0;
        }

        if (drag_finished_id != 0) {
            if (SignalHandler.is_connected (active_drag, drag_finished_id)) {
                SignalHandler.disconnect (active_drag, drag_finished_id);
            }
            drag_finished_id = 0;
        }
    }

    private void on_gesture_begin (double x, double y) {
        start_x = x;
        start_y = y;
        start_modifiers = gesture.get_current_event_state ();
        var ev = gesture.get_current_event ();
        if (ev != null) {
            start_modifiers |= ev.get_modifier_state ();
        }
        start_valid = true;
    }

    private void on_gesture_end (double offset_x, double offset_y) {
        start_valid = false;
    }

    private void on_gesture_cancel (Gdk.EventSequence? sequence) {
        start_valid = false;
    }

    private void on_gesture_update (double offset_x, double offset_y) {
        if (!start_valid || active_drag != null) {
            return;
        }

        double eff_threshold = threshold.clamp (1.0, 32.0);
        if ((offset_x * offset_x + offset_y * offset_y) < (eff_threshold * eff_threshold)) {
            return;
        }

        if (start_validator != null && !start_validator (offset_x, offset_y, start_modifiers)) {
            return;
        }

        start_valid = false;

        var widget = attached_widget ?? gesture.get_widget ();
        if (widget == null) {
            return;
        }

        var native = widget.get_native ();
        if (native == null) {
            return;
        }

        var surface = native.get_surface ();
        if (surface == null) {
            return;
        }

        var device = gesture.get_device ();
        if (device == null) {
            return;
        }

        var seat = device.get_seat ();
        if (seat != null && device == seat.get_keyboard ()) {
            device = seat.get_pointer ();
        }
        if (device == null) {
            return;
        }

        double dx = Math.round (offset_x);
        double dy = Math.round (offset_y);

        var content = prepare (start_x, start_y);
        if (content == null) {
            return;
        }

        var drag = Gdk.Drag.begin (surface, device, content, actions, dx, dy);
        if (drag == null) {
            return;
        }

        // Claim sequence and reset sibling gestures (such as GestureClick) so
        // releasing the mouse never fires a click after DnD has started.
        gesture.set_state (Gtk.EventSequenceState.CLAIMED);
        var controllers = widget.observe_controllers ();
        uint n_controllers = controllers.get_n_items ();
        for (uint i = 0; i < n_controllers; i++) {
            var ctrl = controllers.get_item (i) as Gtk.EventController;
            if (ctrl != null && ctrl != gesture && ctrl is Gtk.Gesture) {
                ctrl.reset ();
            }
        }

        active_drag = drag;
        icon_paintable = null;

        drag_begin (drag);

        // Reset self after drag_begin so query_current_modifiers(source.gesture)
        // still sees the current event during drag_begin.
        gesture.reset ();

        if (active_drag != drag) {
            return;
        }

        unowned var drag_icon = pantheon_dock_gtk_drag_icon_get_for_drag (drag) as Gtk.DragIcon;
        if (drag_icon != null && drag_icon.get_child () == null && icon_paintable != null) {
            Gtk.DragIcon.set_from_paintable (drag, icon_paintable, icon_hot_x, icon_hot_y);
        }

        drag_finished_id = drag.dnd_finished.connect (on_gdk_drag_finished);
        drag_cancel_id = drag.cancel.connect (on_gdk_drag_cancel);
    }

    private void on_gdk_drag_finished () {
        if (active_drag == null) {
            return;
        }

        var drag = active_drag;
        disconnect_drag_signals ();
        active_drag = null;
        icon_paintable = null;

        bool delete_data = (drag.get_selected_action () == Gdk.DragAction.MOVE);
        drag_end (drag, delete_data);
        drag.drop_done (true);
    }

    private void on_gdk_drag_cancel (Gdk.DragCancelReason reason) {
        if (active_drag == null) {
            return;
        }

        var drag = active_drag;
        disconnect_drag_signals ();
        active_drag = null;
        icon_paintable = null;

        bool handled = drag_cancel (drag, reason);
        drag_end (drag, false);
        drag.drop_done (handled);
    }
}
