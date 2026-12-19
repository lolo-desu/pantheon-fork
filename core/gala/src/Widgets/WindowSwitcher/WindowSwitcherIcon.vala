/*
 * Copyright 2023-2026 elementary, Inc. <https://elementary.io>
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

public class Gala.WindowSwitcherIcon : CanvasActor {
    private const int ICON_SIZE = 64;
    private const int ICON_PADDING = 8;
    public const int HIGHLIGHT_BORDER_RADIUS = 10;

    public Meta.Window window { get; construct; }
    public float monitor_scale { get; construct set; }

    private bool _selected = false;
    public bool selected {
        get {
            return _selected;
        }
        set {
            if (_selected != value) {
                _selected = value;
                content.invalidate ();
            }

            get_accessible ().notify_state_change (Atk.StateType.SELECTED, value);
            get_accessible ().notify_state_change (Atk.StateType.FOCUSED, value);
        }
    }

    private WindowIcon? icon_actor = null;
    private ulong color_scheme_id = 0;

    public WindowSwitcherIcon (Meta.Window window, float monitor_scale) {
        Object (window: window, monitor_scale: monitor_scale);
    }

    construct {
        layout_manager = new Clutter.BinLayout ();
        reactive = true;

        reload_icon ();

        unowned var style_manager = Drawing.StyleManager.get_instance ();
        color_scheme_id = style_manager.notify["prefers-color-scheme"].connect (() => content.invalidate ());

        get_accessible ().accessible_name = window.title;
        get_accessible ().accessible_role = LIST_ITEM;
        get_accessible ().notify_state_change (Atk.StateType.FOCUSABLE, true);

        notify["monitor-scale"].connect (() => {
            reload_icon ();
            content.invalidate ();
        });
    }

    public override void destroy () {
        unowned var style_manager = Drawing.StyleManager.get_instance ();
        if (color_scheme_id != 0) {
            SignalHandler.disconnect (style_manager, color_scheme_id);
            color_scheme_id = 0;
        }

        base.destroy ();
    }

    private void reload_icon () {
        remove_all_children ();

        var margin = Utils.scale_to_int (ICON_PADDING, monitor_scale);
        icon_actor = new WindowIcon (window, Utils.scale_to_int (ICON_SIZE, monitor_scale)) {
            margin_top = margin,
            margin_right = margin,
            margin_bottom = margin,
            margin_left = margin
        };
        add_child (icon_actor);
    }

    protected override void draw (Cairo.Context ctx, int width, int height) {
        ctx.save ();
        ctx.set_operator (Cairo.Operator.CLEAR);
        ctx.paint ();
        ctx.restore ();

        if (!_selected || width <= 0 || height <= 0) {
            return;
        }

        var is_dark = Drawing.StyleManager.get_instance ().prefers_color_scheme == Drawing.StyleManager.ColorScheme.DARK;
        var stroke = (double) Utils.scale_to_int (1, monitor_scale);
        var half = stroke / 2.0;
        var outer_radius = (double) Utils.scale_to_int (HIGHLIGHT_BORDER_RADIUS, monitor_scale);
        var radius = double.max (0.0, outer_radius - half);

        ctx.save ();
        ctx.set_operator (Cairo.Operator.OVER);

        Drawing.Utilities.cairo_rounded_rectangle (
            ctx,
            half,
            half,
            double.max (stroke * 2.0, width - stroke),
            double.max (stroke * 2.0, height - stroke),
            radius
        );

        if (is_dark) {
            ctx.set_source_rgba (1.0, 1.0, 1.0, 0.14);
        } else {
            ctx.set_source_rgba (1.0, 1.0, 1.0, 0.72);
        }
        ctx.fill_preserve ();

        ctx.set_line_width (stroke);
        if (is_dark) {
            ctx.set_source_rgba (1.0, 1.0, 1.0, 0.22);
        } else {
            ctx.set_source_rgba (0.0, 0.0, 0.0, 0.12);
        }
        ctx.stroke ();

        ctx.restore ();
    }
}
