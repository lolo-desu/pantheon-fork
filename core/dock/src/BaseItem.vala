/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2025 elementary, Inc. (https://elementary.io)
 */

public class Dock.BaseItem : Gtk.Box {
    public enum State {
        ACTIVE,
        INACTIVE,
        HIDDEN
    }

    public enum Group {
        NONE,
        LAUNCHER,
        WORKSPACE
    }

    protected static GLib.Settings dock_settings;

    static construct {
        dock_settings = new GLib.Settings ("io.elementary.dock");
    }

    public signal void revealed_done ();

    /**
     * The group in the dock this item belongs to. This is used to allow DND
     * only within that group.
     */
    public Group group { get; construct; }

    private const Gdk.ModifierType EDIT_DRAG_MODIFIERS =
        Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK | Gdk.ModifierType.ALT_MASK;

    public int icon_size { get; set; }
    public double current_pos { get; set; }
    public new string tooltip_text { get; set; }
    public bool edit_drag_mode { get; protected set; default = false; }

    private bool drag_in_progress = false;
    private Gdk.ModifierType press_modifiers = 0;
    private unowned BaseItem? last_reordered_source = null;

    private bool _moving;
    public bool moving {
        get { return _moving; }
        set {
            _moving = value;

            if (value) {
                reset_zoom_state ();
                bin.width_request = bin.get_width ();
                bin.height_request = bin.get_height ();

                if (group == Group.LAUNCHER && !edit_drag_mode && drag_in_progress) {
                    overlay.visible = true;
                    add_css_class ("drag-placeholder");
                } else {
                    remove_css_class ("drag-placeholder");
                    overlay.visible = false;
                }
            } else {
                bin.width_request = -1;
                bin.height_request = -1;
                remove_css_class ("drag-placeholder");
                overlay.visible = true;
            }

            ItemManager.get_default ().wake_zoom_animation ();
        }
    }

    public State state { get; set; }

    protected Gtk.Overlay overlay;
    protected Gtk.GestureClick gesture_click;
    protected ImmediateDragSource? drag_source = null;

    private ZoomBin zoom_bin;
    protected Granite.Bin bin { get; private set; }

    internal double zoom_scale = 1.0;
    internal double zoom_scale_vel = 0.0;
    internal double zoom_tx = 0.0;
    internal double zoom_tx_vel = 0.0;
    internal double zoom_ty = 0.0;
    internal double zoom_ty_vel = 0.0;
    internal double zoom_press = 0.0;
    internal double zoom_press_vel = 0.0;
    internal bool zoom_pressed = false;

    private Adw.TimedAnimation fade;
    private Adw.TimedAnimation reveal;
    private Adw.TimedAnimation timed_animation;

    // Motion events have to be handled in children because of popover menu
    protected Gtk.Popover popover_tooltip;
    private Gtk.Popover? _popover_menu = null;
    private ulong popover_closed_handler_id = 0;
    protected Gtk.Popover? popover_menu {
        get { return _popover_menu; }
        set {
            if (_popover_menu != null && popover_closed_handler_id != 0) {
                if (SignalHandler.is_connected (_popover_menu, popover_closed_handler_id)) {
                    SignalHandler.disconnect (_popover_menu, popover_closed_handler_id);
                }
                popover_closed_handler_id = 0;
            }
            _popover_menu = value;
            if (_popover_menu != null) {
                popover_closed_handler_id = _popover_menu.closed.connect (() => {
                    ItemManager.get_default ().wake_zoom_animation ();
                });
            }
        }
    }

    private int drag_offset_x = 0;
    private int drag_offset_y = 0;
    private uint open_tooltip_timeout_id = 0;

    protected BaseItem () {}

    construct {
        orientation = VERTICAL;

        overlay = new Gtk.Overlay () {
            overflow = VISIBLE
        };
        overlay.add_css_class ("item-overlay");

        // We need the bin because we need the animation to run even if the overlay is not visible
        zoom_bin = new ZoomBin () {
            child = overlay
        };
        zoom_bin.add_css_class ("item-bin");
        bin = zoom_bin;

        append (bin);
        append (new BottomMargin ());

        var tooltip_label = new Gtk.Label (null) {
            use_markup = true
        };

        popover_tooltip = new PopoverTooltip () {
            position = TOP,
            child = tooltip_label,
            autohide = false,
            can_focus = false,
            can_target = false,
            focusable = false,
            has_arrow = false
        };
        // We need to set offset because dock window's height is 1px larger than its visible area
        // If we don't do that, the struts prevent tooltip from showing
        popover_tooltip.set_offset (0, -1);
        popover_tooltip.set_parent (this);

        bind_property ("tooltip-text", tooltip_label, "label");

        icon_size = dock_settings.get_int ("icon-size");
        dock_settings.changed["icon-size"].connect (() => {
            icon_size = dock_settings.get_int ("icon-size");
        });

        fade = new Adw.TimedAnimation (
            this, 0, 1,
            Granite.TRANSITION_DURATION_OPEN,
            new Adw.CallbackAnimationTarget ((val) => {
                opacity = val;
            })
        ) {
            easing = EASE_IN_OUT_QUAD
        };

        reveal = new Adw.TimedAnimation (
            bin, icon_size, 0,
            Granite.TRANSITION_DURATION_OPEN,
            new Adw.CallbackAnimationTarget ((val) => {
                bin.allocate (icon_size, icon_size, -1,
                    new Gsk.Transform ().translate (Graphene.Point () { y = (float) val }
                ));
            })
        );

        reveal.done.connect (set_revealed_finish);

        var animation_target = new Adw.CallbackAnimationTarget ((val) => {
            if (parent is Gtk.Fixed) {
                ((Gtk.Fixed) parent).move (this, val, 0);
            }
            current_pos = val;
        });

        timed_animation = new Adw.TimedAnimation (
            this,
            0,
            0,
            200,
            animation_target
        ) {
            easing = EASE_IN_OUT_QUAD
        };

        var motion_controller = new Gtk.EventControllerMotion ();
        motion_controller.enter.connect (() => {
            wait_and_show_tooltip (100);
        });
        motion_controller.leave.connect (() => {
            set_zoom_pressed (false);

            if (open_tooltip_timeout_id > 0) {
                GLib.Source.remove (open_tooltip_timeout_id);
                open_tooltip_timeout_id = 0;
            }

            if (popover_tooltip.visible) {
                popover_tooltip.popdown ();
            }
        });

        add_controller (motion_controller);

        gesture_click = new Gtk.GestureClick ();
        gesture_click.pressed.connect (() => {
            if (open_tooltip_timeout_id > 0) {
                GLib.Source.remove (open_tooltip_timeout_id);
                open_tooltip_timeout_id = 0;
            }
            if (popover_tooltip.visible) {
                popover_tooltip.popdown ();
            }
            press_modifiers = query_current_modifiers (gesture_click);
            unowned var gtk_settings = Gtk.Settings.get_default ();
            bool anim_enabled = gtk_settings == null || gtk_settings.gtk_enable_animations;
            if (!moving &&
                anim_enabled &&
                DockSettings.get_default ().dock_hover_zoom &&
                gesture_click.get_current_button () == Gdk.BUTTON_PRIMARY) {
                set_zoom_pressed (true);
            } else {
                set_zoom_pressed (false);
                ItemManager.get_default ().wake_zoom_animation ();
            }
        });
        gesture_click.released.connect (() => {
            if (!drag_in_progress) {
                press_modifiers = 0;
            }
            set_zoom_pressed (false);
            if (gesture_click.get_current_button () != Gdk.BUTTON_PRIMARY) {
                ItemManager.get_default ().wake_zoom_animation ();
            }
        });
        gesture_click.cancel.connect (() => {
            set_zoom_pressed (false);
        });
        gesture_click.stopped.connect (() => {
            set_zoom_pressed (false);
        });
        add_controller (gesture_click);

        unmap.connect (() => {
            reset_zoom_state ();
            ItemManager.get_default ().wake_zoom_animation ();
        });

        if (group == NONE) {
            return;
        }

        var drop_target = new Gtk.DropTarget (typeof (BaseItem), Gdk.DragAction.MOVE | Gdk.DragAction.COPY) {
            preload = true
        };
        add_controller (drop_target);
        drop_target.enter.connect (on_drop_enter);
        drop_target.motion.connect (on_drop_motion);
        drop_target.leave.connect (on_drop_leave);
        drop_target.drop.connect (on_drop);

        drag_source = new ImmediateDragSource () {
            actions = Gdk.DragAction.MOVE | Gdk.DragAction.COPY
        };
        drag_source.set_start_validator ((offset_x, offset_y, start_mods) => {
            if (group != Group.LAUNCHER) {
                return true;
            }
            var mods = press_modifiers | start_mods | query_current_modifiers (drag_source.gesture);
            if ((mods & EDIT_DRAG_MODIFIERS) != 0) {
                return true;
            }
            // Plain launcher drags only exist for pulling icons up out of the Dock.
            // Ignore small horizontal jitter during quick clicks so GestureClick is never stolen.
            bool upward_pull = (offset_y <= -14.0) && (-offset_y >= Math.fabs (offset_x) * 0.6);
            double dist_sq = offset_x * offset_x + offset_y * offset_y;
            return upward_pull || dist_sq >= (28.0 * 28.0);
        });
        drag_source.attach_to (this);
        drag_source.prepare.connect (on_drag_prepare);
        drag_source.drag_begin.connect (on_drag_begin);
        drag_source.drag_cancel.connect (on_drag_cancel);
        drag_source.drag_end.connect (on_drag_end);
    }

    ~BaseItem () {
        if (_popover_menu != null && popover_closed_handler_id != 0) {
            if (SignalHandler.is_connected (_popover_menu, popover_closed_handler_id)) {
                SignalHandler.disconnect (_popover_menu, popover_closed_handler_id);
            }
            popover_closed_handler_id = 0;
        }
        if (open_tooltip_timeout_id > 0) {
            GLib.Source.remove (open_tooltip_timeout_id);
            open_tooltip_timeout_id = 0;
        }

        popover_tooltip.unparent ();
        popover_tooltip.dispose ();
    }

    public uint get_index () {
        var item_group = get_ancestor (typeof (ItemGroup)) as ItemGroup;
        return item_group?.get_index_for_item (this) ?? Gtk.INVALID_LIST_POSITION;
    }

    public void set_revealed (bool revealed) {
        if (!revealed) {
            if (popover_menu != null && popover_menu.visible) {
                popover_menu.popdown ();
            }
            set_zoom_pressed (false);
            ItemManager.get_default ().wake_zoom_animation ();
        }

        fade.skip ();
        reveal.skip ();

        // Avoid a stutter at the beginning
        opacity = 0;
        // clip launcher to dock size until we finish animating
        overflow = HIDDEN;

        fade.reverse = reveal.reverse = !revealed;

        if (revealed) {
            fade.duration = Granite.TRANSITION_DURATION_OPEN;

            reveal.duration = Granite.TRANSITION_DURATION_OPEN;
            reveal.easing = EASE_OUT_BACK;
        } else {
            fade.duration = Granite.TRANSITION_DURATION_CLOSE;

            reveal.duration = Granite.TRANSITION_DURATION_CLOSE;
            reveal.easing = EASE_IN_OUT_QUAD;
        }

        fade.play ();
        reveal.play ();
    }

    private void set_revealed_finish () {
        overflow = VISIBLE;
        revealed_done ();
    }

    /**
     * Makes the launcher animate a move to the given position. Make sure to
     * always use this instead of manually calling Gtk.Fixed.move on the manager
     * when moving a launcher so that its current_pos is always up to date.
     */
    public void animate_move (double new_position) {
        if (timed_animation.value_to == new_position) {
            return;
        }

        timed_animation.value_from = current_pos;
        timed_animation.value_to = new_position;

        timed_animation.play ();
    }

    /**
     * If the icon group isn't needed anymore call this otherwise it won't be freed.
     */
    public virtual void cleanup () {
        if (_popover_menu != null && popover_closed_handler_id != 0) {
            if (SignalHandler.is_connected (_popover_menu, popover_closed_handler_id)) {
                SignalHandler.disconnect (_popover_menu, popover_closed_handler_id);
            }
            popover_closed_handler_id = 0;
        }
        reset_zoom_state ();
        fade = null;
        reveal = null;
        timed_animation = null;
    }

    protected Gdk.ModifierType query_current_modifiers (Gtk.EventController? controller = null) {
        Gdk.ModifierType state = 0;
        if (controller != null) {
            state |= controller.get_current_event_state ();
            var ev = controller.get_current_event ();
            if (ev != null) {
                state |= ev.get_modifier_state ();
            }
        }
        var main_win = get_root () as MainWindow;
        if (main_win != null) {
            state |= main_win.live_modifiers;
        }
        var display = get_display () ?? Gdk.Display.get_default ();
        if (display != null) {
            var seat = display.get_default_seat ();
            if (seat != null) {
                var keyboard = seat.get_keyboard ();
                if (keyboard != null) {
                    state |= keyboard.get_modifier_state ();
                }
                var pointer = seat.get_pointer ();
                if (pointer != null) {
                    state |= pointer.get_modifier_state ();
                }
            }
        }
        return state;
    }

    internal void promote_to_edit_drag_mode () {
        if (edit_drag_mode) {
            return;
        }
        edit_drag_mode = true;
        if (moving) {
            remove_css_class ("drag-placeholder");
            overlay.visible = false;
        }
        on_edit_drag_mode_promoted ();
    }

    protected virtual void on_edit_drag_mode_promoted () {}

    private Gdk.ContentProvider? on_drag_prepare (double x, double y) {
        drag_offset_x = (int) x;
        drag_offset_y = (int) y;

        if (group == Group.LAUNCHER) {
            var state = press_modifiers | drag_source.start_modifiers | query_current_modifiers (drag_source.gesture);
            edit_drag_mode = ((state & EDIT_DRAG_MODIFIERS) != 0);
        } else {
            edit_drag_mode = true;
        }

        var val = Value (typeof (BaseItem));
        val.set_object (this);
        return new Gdk.ContentProvider.for_value (val);
    }

    private void on_drag_begin (ImmediateDragSource source, Gdk.Drag drag) {
        WorkspaceGridPopover.close_active ();

        if (open_tooltip_timeout_id > 0) {
            GLib.Source.remove (open_tooltip_timeout_id);
            open_tooltip_timeout_id = 0;
        }
        if (popover_tooltip.visible) {
            popover_tooltip.popdown ();
        }

        if (group == Group.LAUNCHER && !edit_drag_mode) {
            var state = press_modifiers | source.start_modifiers | query_current_modifiers (source.gesture);
            if ((state & EDIT_DRAG_MODIFIERS) != 0 ||
                drag.get_selected_action () == Gdk.DragAction.COPY) {
                edit_drag_mode = true;
            }
        }

        var paintable = new Gtk.WidgetPaintable (overlay);
        source.set_icon (paintable.get_current_image (), drag_offset_x, drag_offset_y);

        drag_in_progress = true;
        moving = true;
        drag_started (source, drag);
    }

    protected virtual void drag_started (ImmediateDragSource source, Gdk.Drag drag) {}

    private bool on_drag_cancel (Gdk.Drag drag, Gdk.DragCancelReason reason) {
        drag_in_progress = false;
        press_modifiers = 0;
        moving = false;
        return drag_cancelled (drag, reason);
    }

    protected virtual bool drag_cancelled (Gdk.Drag drag, Gdk.DragCancelReason reason) {
        return true;
    }

    private void on_drag_end () {
        drag_in_progress = false;
        press_modifiers = 0;
        if (moving) {
            moving = false;
        }
        drag_ended ();
        edit_drag_mode = false;
    }

    protected virtual void drag_ended () {}

    private static Gdk.DragAction resolve_accepted_action (Gtk.DropTarget drop_target) {
        var drop = drop_target.get_current_drop ();
        if (drop != null) {
            var actions = drop.get_actions ();
            if ((actions & Gdk.DragAction.MOVE) != 0) {
                return Gdk.DragAction.MOVE;
            }
            if ((actions & Gdk.DragAction.COPY) != 0) {
                return Gdk.DragAction.COPY;
            }
        }
        return Gdk.DragAction.MOVE;
    }

    private void maybe_promote_source_edit_mode (Gtk.DropTarget drop_target, BaseItem source_item) {
        if (source_item.group != Group.LAUNCHER || source_item.edit_drag_mode) {
            return;
        }
        var state = source_item.press_modifiers | query_current_modifiers (drop_target);
        var drop = drop_target.get_current_drop ();
        bool copy_only = (drop != null && drop.get_actions () == Gdk.DragAction.COPY);
        if ((state & EDIT_DRAG_MODIFIERS) != 0 || copy_only) {
            source_item.promote_to_edit_drag_mode ();
        }
    }

    private Gdk.DragAction on_drop_enter (Gtk.DropTarget drop_target, double x, double y) {
        last_reordered_source = null;
        var val = drop_target.get_value ();
        if (val != null) {
            var obj = val.get_object ();
            if (obj is BaseItem) {
                maybe_promote_source_edit_mode (drop_target, (BaseItem) obj);
            }
            if (is_allowed_drop (val)) {
                var src = (BaseItem) obj;
                last_reordered_source = src;
                calculate_dnd_move (src, x, y);
                return resolve_accepted_action (drop_target);
            }
            if (obj == this) {
                return (group == Group.LAUNCHER && !edit_drag_mode) ? (Gdk.DragAction) 0 : resolve_accepted_action (drop_target);
            }
            if (obj != null) {
                return on_foreign_drop_enter (obj, x, y);
            }
        }

        return resolve_accepted_action (drop_target);
    }

    private Gdk.DragAction on_drop_motion (Gtk.DropTarget drop_target, double x, double y) {
        var val = drop_target.get_value ();
        if (val != null) {
            var obj = val.get_object ();
            if (obj is BaseItem) {
                maybe_promote_source_edit_mode (drop_target, (BaseItem) obj);
            }
            if (is_allowed_drop (val)) {
                var src = (BaseItem) obj;
                if (src != last_reordered_source) {
                    last_reordered_source = src;
                    calculate_dnd_move (src, x, y);
                }
                return resolve_accepted_action (drop_target);
            }
            if (obj == this) {
                return (group == Group.LAUNCHER && !edit_drag_mode) ? (Gdk.DragAction) 0 : resolve_accepted_action (drop_target);
            }
            if (obj != null) {
                return on_foreign_drop_motion (obj, x, y);
            }
        }

        return resolve_accepted_action (drop_target);
    }

    private void on_drop_leave () {
        last_reordered_source = null;
        on_foreign_drop_leave ();
    }

    protected virtual Gdk.DragAction on_foreign_drop_enter (Object obj, double x, double y) {
        return 0;
    }

    protected virtual Gdk.DragAction on_foreign_drop_motion (Object obj, double x, double y) {
        return 0;
    }

    protected virtual void on_foreign_drop_leave () {}

    protected virtual bool on_foreign_drop (Object obj) {
        return false;
    }

    /**
     * Calculates which side of #this source should be moved to.
     * Depends on the direction from which the mouse cursor entered
     * and whether source is already next to #this.
     *
     * @param source the launcher that's currently being reordered
     * @param x pointer x position
     * @param y pointer y position
     */
    public void calculate_dnd_move (BaseItem source, double x, double y) {
        var launcher_manager = ItemManager.get_default ();
        launcher_manager.move_launcher_after (source, (int) get_index ());
    }

    private bool on_drop (Value val) {
        last_reordered_source = null;
        if (is_allowed_drop (val)) {
            ((BaseItem) val.get_object ()).moving = false;
            return true;
        }
        var obj = val.get_object ();
        if (obj == this) {
            if (group == Group.LAUNCHER && !edit_drag_mode) {
                return false;
            }
            moving = false;
            return true;
        }
        if (obj != null && on_foreign_drop (obj)) {
            if (obj is BaseItem) {
                ((BaseItem) obj).moving = false;
            }
            return true;
        }
        return false;
    }

    private bool is_allowed_drop (Value val) {
        var obj = val.get_object ();
        if (obj == null || !(obj is BaseItem) || obj == this) {
            return false;
        }
        var source_item = (BaseItem) obj;
        if (source_item.group != group) {
            return false;
        }
        if (source_item.group == Group.LAUNCHER && !source_item.edit_drag_mode) {
            return false;
        }
        return true;
    }

    private void wait_and_show_tooltip (uint delay_ms) {
        if (!moving && (popover_menu == null || !popover_menu.visible) && tooltip_text != null) {
            // Add timeout to avoid "Error 71 (Protocol error) dispatching to Wayland display".
            // This error is probably caused by a bug in GTK caused by the Nvidia driver at least up to v580.
            // See https://github.com/elementary/dock/issues/559

            open_tooltip_timeout_id = GLib.Timeout.add_once (delay_ms, () => {
                open_tooltip_timeout_id = 0;
                if (!moving && (popover_menu == null || !popover_menu.visible)) {
                    popover_tooltip.popup ();
                }
            });
        }
    }

    public bool has_open_popover_menu () {
        return popover_menu != null && popover_menu.visible;
    }

    internal void set_zoom_pressed (bool pressed) {
        if (zoom_pressed == pressed) {
            return;
        }

        zoom_pressed = pressed;
        ItemManager.get_default ().wake_zoom_animation ();
    }

    internal void apply_zoom_transform (double scale, double tx, double ty) {
        if (zoom_bin != null) {
            zoom_bin.set_zoom_transform (scale, tx, ty);
        }
    }

    internal void reset_zoom_state () {
        zoom_pressed = false;
        zoom_press = 0.0;
        zoom_press_vel = 0.0;
        zoom_scale = 1.0;
        zoom_scale_vel = 0.0;
        zoom_tx = 0.0;
        zoom_tx_vel = 0.0;
        zoom_ty = 0.0;
        zoom_ty_vel = 0.0;

        if (zoom_bin != null) {
            zoom_bin.reset_zoom_transform ();
        }
    }

    private class PopoverTooltip : Gtk.Popover {
        class construct {
            set_css_name ("tooltip");
        }
    }
}

/**
 * Lightweight GPU-composited transform wrapper for Dock items.
 * Transforms only at snapshot() time (zero CSS churn, zero relayout, rock-solid hit-testing)
 * around the exact bottom-center pivot so icons grow cleanly upward off the dock shelf.
 */
public class Dock.ZoomBin : Granite.Bin {
    public double zoom_scale { get; private set; default = 1.0; }
    public double zoom_tx { get; private set; default = 0.0; }
    public double zoom_ty { get; private set; default = 0.0; }

    construct {
        overflow = Gtk.Overflow.VISIBLE;
    }

    public bool set_zoom_transform (double scale, double tx, double ty) {
        bool changed =
            Math.fabs (scale - zoom_scale) > 1e-5 ||
            Math.fabs (tx - zoom_tx) > 1e-4 ||
            Math.fabs (ty - zoom_ty) > 1e-4;

        if (!changed) {
            return false;
        }

        zoom_scale = scale;
        zoom_tx = tx;
        zoom_ty = ty;
        queue_draw ();
        return true;
    }

    public void reset_zoom_transform () {
        set_zoom_transform (1.0, 0.0, 0.0);
    }

    public override void snapshot (Gtk.Snapshot snapshot) {
        if (child == null) {
            return;
        }

        if (Math.fabs (zoom_scale - 1.0) <= 1e-4 &&
            Math.fabs (zoom_tx) <= 1e-3 &&
            Math.fabs (zoom_ty) <= 1e-3) {
            base.snapshot (snapshot);
            return;
        }

        float w = (float) get_width ();
        float h = (float) get_height ();
        if (w <= 0.0f || h <= 0.0f) {
            base.snapshot (snapshot);
            return;
        }

        float cx = w * 0.5f;

        snapshot.save ();
        snapshot.translate (Graphene.Point () {
            x = cx + (float) zoom_tx,
            y = h + (float) zoom_ty
        });
        snapshot.scale ((float) zoom_scale, (float) zoom_scale);
        snapshot.translate (Graphene.Point () {
            x = -cx,
            y = -h
        });

        base.snapshot (snapshot);
        snapshot.restore ();
    }
}
