/*
 * Copyright 2021 Aral Balkan <mail@ar.al>
 * Copyright 2020 Mark Story <mark@mark-story.com>
 * Copyright 2017 Popye <sailor3101@gmail.com>
 * Copyright 2014 Tom Beckmann
 * Copyright 2023-2026 elementary, Inc. <https://elementary.io>
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

public class Gala.WindowSwitcher : AbstractSwitcher, GestureTarget, RootTarget {
    private const double GESTURE_STEP = 0.2;
    private const int CARD_PADDING = 10;
    private const int ICON_SPACING = 6;
    private const int MIN_MONITOR_OFFSET = 64;
    private const int CARD_BORDER_RADIUS = WindowSwitcherIcon.HIGHLIGHT_BORDER_RADIUS + CARD_PADDING;

    public bool opened { get; private set; default = false; }

    private GestureController gesture_controller;
    private int modifier_mask;
    private Gala.ModalProxy? modal_proxy;
    private int previous_icon_index = 0;
    private bool mouse_active = true;
    private uint hover_timeout_id = 0;
    private WindowSwitcherPreview? preview = null;

    private WindowSwitcherIcon? _current_icon = null;
    private WindowSwitcherIcon? current_icon {
        get {
            return _current_icon;
        }
        set {
            if (_current_icon != null) {
                _current_icon.selected = false;
            }

            _current_icon = value;
            if (_current_icon != null) {
                _current_icon.selected = true;
                _current_icon.grab_key_focus ();
            }

            if (opened) {
                update_preview ();
            }
        }
    }

    public WindowSwitcher (WindowManager wm) {
        base (wm);
    }

    construct {
        // Remove the bottom caption label added by AbstractSwitcher so the switcher
        // displays icons only with symmetrical 8px padding on all four sides.
        unowned var caption_actor = container.get_next_sibling ();
        if (caption_actor != null) {
            remove_child (caption_actor);
        }

        container.x_align = Clutter.ActorAlign.CENTER;
        container.y_align = Clutter.ActorAlign.CENTER;

        // Replace AbstractSwitcher's effects so the outer recessed dock track uses native
        // Pantheon 8 frosted blur and soft grounded shadow with a 16px concentric radius.
        clear_effects ();

        var card_shadow = new ShadowEffect ("window-switcher", monitor_scale) {
            border_radius = CARD_BORDER_RADIUS,
            shadow_opacity = 135
        };
        bind_property ("monitor-scale", card_shadow, "monitor-scale");
        add_effect (card_shadow);

        var card_blur = new BackgroundBlurEffect (40, CARD_BORDER_RADIUS, monitor_scale);
        bind_property ("monitor-scale", card_blur, "monitor-scale");
        add_effect (card_blur);

        notify["monitor-scale"].connect (update_layout_metrics);
        update_layout_metrics ();

        preview = new WindowSwitcherPreview ();

        gesture_controller = new GestureController (SWITCH_WINDOWS) {
            overshoot_upper_clamp = int.MAX,
            overshoot_lower_clamp = int.MIN,
            snap = false
        };
        gesture_controller.add_trigger (new GlobalTrigger (SWITCH_WINDOWS, wm));
        gesture_controller.notify["recognizing"].connect (recognizing_changed);
        add_gesture_controller (gesture_controller);

        get_accessible ().accessible_name = _("Window switcher");

        container.button_release_event.connect (container_mouse_release);
    }

    public override void destroy () {
        if (hover_timeout_id != 0) {
            Source.remove (hover_timeout_id);
            hover_timeout_id = 0;
        }

        if (preview != null) {
            preview.clear ();
            unowned var preview_parent = preview.get_parent ();
            if (preview_parent != null) {
                preview_parent.remove_child (preview);
            }
            preview.destroy ();
            preview = null;
        }

        base.destroy ();
    }

    private void update_layout_metrics () {
        var padding = Utils.scale_to_int (CARD_PADDING, monitor_scale);
        container.margin_left = padding;
        container.margin_right = padding;
        container.margin_top = padding;
        container.margin_bottom = padding;

        var flow_layout = container.layout_manager as Clutter.FlowLayout;
        if (flow_layout != null) {
            var spacing = Utils.scale_to_int (ICON_SPACING, monitor_scale);
            flow_layout.column_spacing = spacing;
            flow_layout.row_spacing = spacing;
        }

        content.invalidate ();
    }

    protected override void get_preferred_width (float for_height, out float min_width, out float natural_width) {
        min_width = 0;

        float layout_min = 0;
        float layout_nat = 0;
        if (layout_manager != null) {
            layout_manager.get_preferred_width (this, for_height, out layout_min, out layout_nat);
        } else {
            float container_nat_width = 0;
            container.get_preferred_width (for_height, null, out container_nat_width);
            layout_nat = container_nat_width + container.margin_left + container.margin_right;
        }

        unowned var display = wm.get_display ();
        var geom = display.get_monitor_geometry (display.get_current_monitor ());
        var max_width = geom.width - Utils.scale_to_int (MIN_MONITOR_OFFSET * 2, monitor_scale);

        natural_width = float.min (max_width, layout_nat);
    }

    protected override void draw (Cairo.Context ctx, int width, int height) {
        ctx.save ();
        ctx.set_operator (Cairo.Operator.CLEAR);
        ctx.paint ();
        ctx.restore ();

        if (width <= 0 || height <= 0) {
            return;
        }

        var is_dark = Drawing.StyleManager.get_instance ().prefers_color_scheme == Drawing.StyleManager.ColorScheme.DARK;
        var stroke_width = Utils.scale_to_int (1, monitor_scale);
        var half_stroke = stroke_width / 2.0;
        var outer_radius = Utils.scale_to_int (CARD_BORDER_RADIUS, monitor_scale);
        var card_radius = double.max (0.0, outer_radius - half_stroke);

        ctx.save ();

        // Clean native Pantheon 8 frosted surface paired with BackgroundBlurEffect
        ctx.set_operator (Cairo.Operator.SOURCE);
        Drawing.Utilities.cairo_rounded_rectangle (
            ctx,
            half_stroke,
            half_stroke,
            width - stroke_width,
            height - stroke_width,
            card_radius
        );

        if (is_dark) {
            ctx.set_source_rgba (36.0 / 255.0, 38.0 / 255.0, 42.0 / 255.0, 0.78);
        } else {
            ctx.set_source_rgba (244.0 / 255.0, 245.0 / 255.0, 247.0 / 255.0, 0.78);
        }
        ctx.fill_preserve ();

        // Crisp 1px outer hairline border
        ctx.set_operator (Cairo.Operator.OVER);
        ctx.set_line_width (stroke_width);
        if (is_dark) {
            ctx.set_source_rgba (0.0, 0.0, 0.0, 0.55);
        } else {
            ctx.set_source_rgba (0.0, 0.0, 0.0, 0.16);
        }
        ctx.stroke ();

        // Subtle 1px inner highlight rim
        var inner_inset = stroke_width * 1.5;
        if (width > inner_inset * 2.0 && height > inner_inset * 2.0) {
            Drawing.Utilities.cairo_rounded_rectangle (
                ctx,
                inner_inset,
                inner_inset,
                width - inner_inset * 2.0,
                height - inner_inset * 2.0,
                double.max (0.0, outer_radius - inner_inset)
            );
            ctx.set_line_width (stroke_width);
            if (is_dark) {
                ctx.set_source_rgba (1.0, 1.0, 1.0, 0.10);
            } else {
                ctx.set_source_rgba (1.0, 1.0, 1.0, 0.65);
            }
            ctx.stroke ();
        }

        ctx.restore ();
    }

    private void ensure_preview_layer () {
        unowned var parent = get_parent ();
        if (parent == null || preview == null) {
            return;
        }

        if (preview.get_parent () != parent) {
            unowned var old_parent = preview.get_parent ();
            if (old_parent != null) {
                old_parent.remove_child (preview);
            }
            parent.insert_child_below (preview, this);
        } else {
            parent.set_child_below_sibling (preview, this);
        }
    }

    private void update_preview () {
        if (!opened || preview == null) {
            return;
        }

        ensure_preview_layer ();
        var current_window = _current_icon != null ? _current_icon.window : null;
        preview.show_window (current_window);
    }

    public void propagate (GestureTarget.UpdateType update_type, GestureAction action, double progress) {
        if (update_type != UPDATE || container.get_n_children () == 0) {
            return;
        }

        var new_index = (int) Math.round (progress / GESTURE_STEP);
        var is_step = new_index != previous_icon_index;

        previous_icon_index = new_index;

        if (container.get_n_children () == 1 && current_icon != null && is_step) {
            InternalUtils.bell_notify (wm.get_display ());
            return;
        }

        var current_index = new_index % container.get_n_children ();

        if (current_index < 0) {
            current_index = container.get_n_children () + current_index;
        }

        var new_icon = (WindowSwitcherIcon) container.get_child_at_index (current_index);
        if (new_icon != current_icon) {
            current_icon = new_icon;
        }
    }

    private void select_icon (WindowSwitcherIcon? icon) {
        if (icon == null) {
            gesture_controller.progress = 0;
            current_icon = null;
            return;
        }

        int index = 0;
        for (var child = container.get_first_child (); child != null; child = child.get_next_sibling ()) {
            if (child == icon) {
                gesture_controller.progress = index * GESTURE_STEP;
                break;
            }
            index++;
        }
    }

    public void handle_switch_windows (
        Meta.Display display, Meta.Window? window,
        Clutter.KeyEvent? event, Meta.KeyBinding binding
    ) {
        if (gesture_controller.recognizing) {
            return;
        }

        var workspace = display.get_workspace_manager ().get_active_workspace ();

        // copied from gnome-shell, finds the primary modifier in the mask
        var mask = binding.get_mask ();
        if (mask == 0) {
            modifier_mask = 0;
        } else {
            modifier_mask = 1;
            while (mask > 1) {
                mask >>= 1;
                modifier_mask <<= 1;
            }
        }

        if (!opened) {
            bool windows_exist;
            if (binding.get_name ().has_prefix ("switch-group")) {
                windows_exist = collect_current_windows (display, workspace);
            } else {
                windows_exist = collect_all_windows (display, workspace);
            }

            if (!windows_exist) {
                return;
            }

            open_switcher ();
        }

        disable_hover ();

        var binding_name = binding.get_name ();
        var backward = binding_name.has_suffix ("-backward");

        next_window (backward);
    }

    private void recognizing_changed () {
        if (gesture_controller.recognizing) {
            unowned var display = wm.get_display ();
            unowned var workspace_manager = display.get_workspace_manager ();
            unowned var active_workspace = workspace_manager.get_active_workspace ();

            var windows_exist = collect_all_windows (display, active_workspace);
            if (!windows_exist) {
                return;
            }
            open_switcher ();
        } else {
            close_switcher (wm.get_display ().get_current_time ());
        }
    }

    private bool collect_all_windows (Meta.Display display, Meta.Workspace? workspace) {
        container.remove_all_children ();
        select_icon (null);

        monitor_scale = Utils.get_ui_scaling_factor (display, display.get_current_monitor ());

        var windows = display.get_tab_list (Meta.TabList.NORMAL, workspace);
        if (windows == null) {
            return false;
        }

        unowned var current_window = display.get_tab_current (Meta.TabList.NORMAL, workspace);
        foreach (unowned var window in windows) {
            var icon = new WindowSwitcherIcon (window, monitor_scale);
            bind_property ("monitor-scale", icon, "monitor-scale");
            add_icon (icon);

            if (window == current_window) {
                select_icon (icon);
            }
        }

        return true;
    }

    private bool collect_current_windows (Meta.Display display, Meta.Workspace? workspace) {
        container.remove_all_children ();
        select_icon (null);

        monitor_scale = Utils.get_ui_scaling_factor (display, display.get_current_monitor ());

        var windows = display.get_tab_list (Meta.TabList.NORMAL, workspace);
        if (windows == null) {
            return false;
        }

        unowned var current_window = display.get_tab_current (Meta.TabList.NORMAL, workspace);
        if (current_window == null) {
            return false;
        }

        unowned var window_tracker = ((WindowManagerGala) wm).window_tracker;
        var app = window_tracker.get_app_for_window (current_window);
        foreach (unowned var window in windows) {
            if (window_tracker.get_app_for_window (window) == app) {
                var icon = new WindowSwitcherIcon (window, monitor_scale);
                bind_property ("monitor-scale", icon, "monitor-scale");
                add_icon (icon);

                if (window == current_window) {
                    select_icon (icon);
                }
            }
        }

        return true;
    }

    private void add_icon (WindowSwitcherIcon icon) {
        container.add_child (icon);
        icon.get_accessible ().accessible_parent = container.get_accessible ();

        icon.motion_event.connect ((_icon, event) => {
            if (mouse_active && current_icon != _icon && !gesture_controller.recognizing) {
                select_icon ((WindowSwitcherIcon) _icon);
            }

            return Clutter.EVENT_PROPAGATE;
        });
    }

    private void open_switcher () {
        unowned var display = wm.get_display ();

        if (container.get_n_children () == 0) {
            InternalUtils.bell_notify (display);
            return;
        }

        if (opened) {
            return;
        }

        disable_hover ();

        //Although we are setting visible via the opacity notify handler anyway
        //we have to set it here manually otherwise the size gotten via get_preferred_size is wrong
        visible = true;

        float width, height;
        get_preferred_size (null, null, out width, out height);

        var geom = display.get_monitor_geometry (display.get_current_monitor ());

        set_position (
            (int) (geom.x + (geom.width - width) / 2),
            (int) (geom.y + (geom.height - height) / 2)
        );

        toggle_display (true);
    }

    private void toggle_display (bool show) {
        if (opened == show) {
            return;
        }

        opened = show;
        if (show) {
            if (modal_proxy == null) {
                modal_proxy = wm.push_modal (get_stage (), true);
                modal_proxy.allow_actions (SWITCH_WINDOWS | LOCATE_POINTER | MEDIA_KEYS);
            }
            update_preview ();
        } else {
            if (preview != null) {
                preview.clear ();
            }
            if (modal_proxy != null) {
                wm.pop_modal (modal_proxy);
                modal_proxy = null;

                get_stage ().set_key_focus (null);
            }
        }

        save_easing_state ();
        set_easing_duration (Utils.get_animation_duration (AnimationDuration.HIDE));
        opacity = show ? 255 : 0;
        restore_easing_state ();
    }

    private void close_switcher (uint32 time, bool cancel = false) {
        if (!opened) {
            return;
        }

        if (preview != null) {
            preview.clear ();
        }

        var window = current_icon != null ? current_icon.window : null;
        if (window != null && !cancel) {
            unowned var workspace = window.get_workspace ();
            if (workspace != null && workspace != wm.get_display ().get_workspace_manager ().get_active_workspace ()) {
                workspace.activate_with_focus (window, time);
            } else {
                window.activate (time);
            }
        }

        toggle_display (false);
    }

    private void next_window (bool backward) {
        gesture_controller.progress += backward ? -GESTURE_STEP : GESTURE_STEP;
    }

    public override void key_focus_out () {
        if (!gesture_controller.recognizing) {
            close_switcher (wm.get_display ().get_current_time ());
        }
    }

    private bool container_mouse_release (Clutter.Event event) {
        if (opened && event.get_button () == Clutter.Button.PRIMARY && !gesture_controller.recognizing) {
            close_switcher (event.get_time ());
        }

        return true;
    }

    public override bool key_release_event (Clutter.Event event) {
        if ((get_current_modifiers () & modifier_mask) == 0 && !gesture_controller.recognizing) {
            close_switcher (event.get_time ());
        }

        return Clutter.EVENT_PROPAGATE;
    }

    public override bool key_press_event (Clutter.Event event) {
        disable_hover ();

        switch (event.get_key_symbol ()) {
            case Clutter.Key.Right:
                if (!gesture_controller.recognizing) {
                    next_window (false);
                }
                return Clutter.EVENT_STOP;
            case Clutter.Key.Left:
                if (!gesture_controller.recognizing) {
                    next_window (true);
                }
                return Clutter.EVENT_STOP;
            case Clutter.Key.Escape:
                close_switcher (event.get_time (), true);
                return Clutter.EVENT_PROPAGATE;
            case Clutter.Key.Return:
                close_switcher (event.get_time (), false);
                return Clutter.EVENT_PROPAGATE;
        }

        return Clutter.EVENT_PROPAGATE;
    }


    private inline Clutter.ModifierType get_current_modifiers () {
        Clutter.ModifierType modifiers;
#if HAS_MUTTER48
        unowned var tracker = wm.get_display ().get_compositor ().get_backend ().get_cursor_tracker ();
#else
        unowned var tracker = wm.get_display ().get_cursor_tracker ();
#endif
        tracker.get_pointer (null, out modifiers);

        return modifiers & Clutter.ModifierType.MODIFIER_MASK;
    }

    private void disable_hover () {
        mouse_active = false;

        if (hover_timeout_id != 0) {
            Source.remove (hover_timeout_id);
        }

        hover_timeout_id = Timeout.add_once (300, () => {
            mouse_active = true;
            hover_timeout_id = 0;
        });
    }
}
