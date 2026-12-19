/*
 * SPDX-License-Identifier: GPL-3.0
 *
 * macOS Dock Folder-Grid Morph Popover in elementary OS 8 GTK4 style for virtual workspaces.
 * Right-clicking a small square virtual desktop smoothly morphs the square upward into a
 * glass window grid (GPU-composited bottom-center scale/lift via native Gdk.FrameClock)
 * and collapses it smoothly back into the square when closing.
 *
 * Uses autohide=false permanently (never mutated while mapped) to avoid GTK4/Wayland
 * xdg_popup grab conflicts with Gtk.DragSource that could otherwise wedge Dock clicks/drags.
 */

public class Dock.WorkspaceMorphBin : Gtk.Widget {
    private const double OPEN_DURATION_MS = 240.0;
    private const double CLOSE_DURATION_MS = 190.0;

    public float anchor_size { get; set; default = 48.0f; }
    public float morph_travel_y { get; set; default = 66.0f; }

    private Gtk.Widget? card_bg = null;
    private Gtk.Widget? arrow_widget = null;
    private Gtk.Widget? content_child = null;

    private double progress = 1.0;
    private double start_progress = 1.0;
    private double target_progress = 1.0;
    private int64 start_time_us = 0;
    private double duration_ms = OPEN_DURATION_MS;
    private bool animating = false;
    private uint tick_id = 0;

    public signal void progress_changed (double progress);
    public signal void close_animation_finished ();

    public WorkspaceMorphBin (Gtk.Widget card_bg, Gtk.Widget arrow_widget, Gtk.Widget content_child) {
        Object ();
        this.card_bg = card_bg;
        this.arrow_widget = arrow_widget;
        this.content_child = content_child;
        this.card_bg.set_parent (this);
        this.arrow_widget.set_parent (this);
        this.content_child.set_parent (this);
    }

    construct {
        layout_manager = new Gtk.BinLayout ();
        overflow = Gtk.Overflow.VISIBLE;
        map.connect (() => {
            if (animating && tick_id == 0) {
                start_time_us = 0;
                start_tick ();
            }
        });
        unmap.connect (stop_tick);
    }

    public override void dispose () {
        stop_tick ();
        if (card_bg != null) {
            card_bg.unparent ();
            card_bg = null;
        }
        if (arrow_widget != null) {
            arrow_widget.unparent ();
            arrow_widget = null;
        }
        if (content_child != null) {
            content_child.unparent ();
            content_child = null;
        }
        base.dispose ();
    }

    public bool is_closing () {
        return animating && target_progress <= 0.0;
    }

    public double get_progress () {
        return progress;
    }

    private static bool animations_enabled () {
        unowned var gtk_settings = Gtk.Settings.get_default ();
        return gtk_settings == null || gtk_settings.gtk_enable_animations;
    }

    public void prepare_open () {
        stop_tick ();
        if (!animations_enabled ()) {
            progress = 1.0;
            start_progress = 1.0;
            target_progress = 1.0;
            animating = false;
            progress_changed (1.0);
            queue_draw ();
            return;
        }

        if (!animating || target_progress <= 0.0) {
            if (progress <= 0.01 || progress >= 0.99) {
                progress = 0.0;
            }
        }
        start_progress = progress;
        target_progress = 1.0;
        duration_ms = OPEN_DURATION_MS * double.max (0.25, 1.0 - start_progress);
        start_time_us = 0;
        animating = true;
        progress_changed (progress);
        queue_draw ();
        start_tick ();
    }

    public void start_close () {
        stop_tick ();
        if (!animations_enabled () || !get_mapped ()) {
            progress = 0.0;
            start_progress = 0.0;
            target_progress = 0.0;
            animating = false;
            progress_changed (0.0);
            close_animation_finished ();
            return;
        }

        start_progress = progress.clamp (0.0, 1.0);
        if (start_progress <= 0.01) {
            progress = 0.0;
            target_progress = 0.0;
            animating = false;
            progress_changed (0.0);
            close_animation_finished ();
            return;
        }

        target_progress = 0.0;
        duration_ms = CLOSE_DURATION_MS * double.max (0.25, start_progress);
        start_time_us = 0;
        animating = true;
        start_tick ();
    }

    public void reset_immediate () {
        stop_tick ();
        progress = 1.0;
        start_progress = 1.0;
        target_progress = 1.0;
        animating = false;
        progress_changed (1.0);
    }

    private void start_tick () {
        if (tick_id == 0) {
            tick_id = add_tick_callback (on_tick);
        }
    }

    public void stop_tick () {
        if (tick_id != 0) {
            remove_tick_callback (tick_id);
            tick_id = 0;
        }
        start_time_us = 0;
    }

    private static double ease_out_quart (double t) {
        double p = 1.0 - t;
        return 1.0 - p * p * p * p;
    }

    private static double ease_in_out_cubic (double t) {
        if (t < 0.5) {
            return 4.0 * t * t * t;
        }
        double p = -2.0 * t + 2.0;
        return 1.0 - (p * p * p) * 0.5;
    }

    private bool on_tick (Gtk.Widget widget, Gdk.FrameClock frame_clock) {
        int64 now_us = frame_clock.get_frame_time ();
        if (start_time_us == 0) {
            start_time_us = now_us;
        }

        double elapsed_ms = (double) (now_us - start_time_us) / 1000.0;
        double raw_t = (duration_ms > 0.0) ? (elapsed_ms / duration_ms).clamp (0.0, 1.0) : 1.0;

        if (target_progress > 0.5) {
            double eased = ease_out_quart (raw_t);
            progress = start_progress + (1.0 - start_progress) * eased;
        } else {
            double eased = ease_in_out_cubic (raw_t);
            progress = start_progress * (1.0 - eased);
        }

        progress_changed (progress);
        queue_draw ();

        if (raw_t >= 1.0) {
            progress = target_progress;
            animating = false;
            tick_id = 0;
            start_time_us = 0;
            progress_changed (progress);

            if (target_progress <= 0.0) {
                close_animation_finished ();
            }
            return Source.REMOVE;
        }

        return Source.CONTINUE;
    }

    private static void build_bubble_path (
        Cairo.Context cr,
        double x,
        double y,
        double w,
        double h,
        double r,
        double arrow_w,
        double arrow_h
    ) {
        double rr = double.min (r, double.min (w * 0.5, h * 0.5));
        double half_aw = arrow_w * 0.5;
        double cx = x + w * 0.5;
        bool has_arrow = (arrow_h > 0.25 && w > (rr * 2.0 + arrow_w + 4.0));

        cr.new_sub_path ();
        // Top-left corner -> top edge -> top-right corner
        cr.arc (x + w - rr, y + rr, rr, -Math.PI * 0.5, 0.0);
        // Right edge -> bottom-right corner
        cr.arc (x + w - rr, y + h - rr, rr, 0.0, Math.PI * 0.5);

        if (has_arrow) {
            // Bottom edge right segment -> seamless integrated downward pointer -> bottom edge left segment
            double tip_r = double.min (2.0, arrow_h * 0.28);
            cr.line_to (cx + half_aw, y + h);
            cr.line_to (cx + tip_r * 0.72, y + h + arrow_h - tip_r * 0.72);
            cr.curve_to (
                cx, y + h + arrow_h,
                cx, y + h + arrow_h,
                cx - tip_r * 0.72, y + h + arrow_h - tip_r * 0.72
            );
            cr.line_to (cx - half_aw, y + h);
        }

        // Bottom-left corner -> left edge -> top-left corner
        cr.arc (x + rr, y + h - rr, rr, Math.PI * 0.5, Math.PI);
        cr.arc (x + rr, y + rr, rr, Math.PI, Math.PI * 1.5);
        cr.close_path ();
    }

    private void snapshot_unified_bubble (
        Gtk.Snapshot snapshot,
        float x,
        float y,
        float w,
        float h,
        float r,
        float arrow_alpha
    ) {
        bool dark = is_dark_theme ();
        bool solid = is_reduce_transparency ();
        double arrow_h = 8.0 * arrow_alpha.clamp (0.0f, 1.0f);
        double arrow_w = 16.0;

        float pad = 16.0f;
        var bounds = Graphene.Rect ().init (x - pad, y - pad, w + pad * 2.0f, h + (float) arrow_h + pad * 2.0f);
        var cr = snapshot.append_cairo (bounds);

        // Clip out the bubble+arrow interior via EVEN_ODD so ZERO drop-shadow pixels ever
        // darken or muddy the translucent frosted glass card interior!
        cr.save ();
        cr.set_fill_rule (Cairo.FillRule.EVEN_ODD);
        cr.rectangle (x - pad, y - pad, w + pad * 2.0, h + arrow_h + pad * 2.0);
        build_bubble_path (cr, x, y, w, h, r, arrow_w, arrow_h);
        cr.clip ();

        // Smooth multi-stop Gaussian-like outer drop shadow strictly outside the bubble
        int steps = 10;
        double max_spread = 9.0;
        double base_alpha = dark ? 0.034 : 0.018;
        for (int i = steps; i >= 1; i--) {
            double t = (double) i / (double) steps;
            double spread = max_spread * t;
            double dy = 1.0 + 3.0 * t;
            double a = base_alpha * (1.0 - t * 0.68);
            build_bubble_path (
                cr,
                x - spread * 0.55,
                y + dy - spread * 0.35,
                w + spread * 1.10,
                h + spread * 0.70,
                r + spread * 0.55,
                arrow_w + spread * 0.40,
                arrow_h > 0.25 ? arrow_h + spread * 0.35 : 0.0
            );
            cr.set_source_rgba (0.0, 0.0, 0.0, a);
            cr.fill ();
        }
        cr.restore ();

        // Single continuous translucent/solid fill (zero seam between card and arrow!)
        double bg_a = solid ? 0.98 : (dark ? 0.60 : 0.68);
        build_bubble_path (cr, x, y, w, h, r, arrow_w, arrow_h);
        if (dark) {
            cr.set_source_rgba (48.0 / 255.0, 48.0 / 255.0, 50.0 / 255.0, bg_a);
        } else {
            cr.set_source_rgba (248.0 / 255.0, 248.0 / 255.0, 249.0 / 255.0, bg_a);
        }
        cr.fill ();

        // Subtle continuous 1px inner highlight along unified silhouette
        build_bubble_path (
            cr,
            x + 1.0,
            y + 1.0,
            double.max (2.0, w - 2.0),
            double.max (2.0, h - 2.0),
            double.max (1.0, r - 1.0),
            double.max (2.0, arrow_w - 2.0),
            arrow_h > 1.2 ? arrow_h - 1.0 : 0.0
        );
        cr.set_line_width (1.0);
        if (dark) {
            cr.set_source_rgba (1.0, 1.0, 1.0, 0.14);
        } else {
            cr.set_source_rgba (1.0, 1.0, 1.0, 0.72);
        }
        cr.stroke ();

        // Single continuous 1px outer border wrapping BOTH card and pointer arrow (no divider!)
        build_bubble_path (cr, x + 0.5, y + 0.5, w - 1.0, h - 1.0, double.max (1.0, r - 0.5), arrow_w, arrow_h);
        cr.set_line_width (1.0);
        if (dark) {
            cr.set_source_rgba (0.0, 0.0, 0.0, 0.65);
        } else {
            cr.set_source_rgba (0.0, 0.0, 0.0, 0.18);
        }
        cr.stroke ();
    }

    private bool is_dark_theme () {
        var settings = Gtk.Settings.get_default ();
        if (settings != null && settings.gtk_application_prefer_dark_theme) {
            return true;
        }
        var granite = Granite.Settings.get_default ();
        return granite != null && granite.prefers_color_scheme == Granite.Settings.ColorScheme.DARK;
    }

    private bool is_reduce_transparency () {
        var root_w = get_root () as Gtk.Widget;
        return root_w != null && root_w.has_css_class ("reduce-transparency");
    }

    public override void snapshot (Gtk.Snapshot snapshot) {
        if (card_bg == null || content_child == null) {
            return;
        }

        float w = (float) get_width ();
        float h = (float) get_height ();
        if (w <= 1.0f || h <= 1.0f) {
            snapshot_child (content_child, snapshot);
            return;
        }

        float cx = w * 0.5f;

        if (!animating && Math.fabs (progress - 1.0) <= 1e-4) {
            snapshot_unified_bubble (snapshot, 0.0f, 0.0f, w, h, 12.0f, 1.0f);
            snapshot_child (content_child, snapshot);
            return;
        }

        float p = (float) progress.clamp (0.0, 1.0);

        float cur_w = anchor_size + (w - anchor_size) * p;
        float cur_h = anchor_size + (h - anchor_size) * p;
        float cur_x = (cx - anchor_size * 0.5f) * (1.0f - p);
        float cur_bottom = (h + morph_travel_y) * (1.0f - p) + h * p;
        float cur_y = cur_bottom - cur_h;
        float cur_r = 6.0f + (12.0f - 6.0f) * p;

        // Layer 1: Unified frosted glass bubble + seamless integrated downward arrow
        float arrow_alpha = ((p - 0.55f) / 0.45f).clamp (0.0f, 1.0f);
        snapshot_unified_bubble (snapshot, cur_x, cur_y, cur_w, cur_h, cur_r, arrow_alpha);

        // Layer 2: Inner icon grid clipped to the morphing rounded rect and scaled ISOTROPICALLY
        var clip_rect = Gsk.RoundedRect ();
        clip_rect.init_from_rect (
            Graphene.Rect ().init (cur_x, cur_y, cur_w, cur_h),
            cur_r
        );

        float s0 = float.min (anchor_size / w, anchor_size / h).clamp (0.22f, 0.46f);
        float s = s0 + (1.0f - s0) * p;

        float cur_cx = cur_x + cur_w * 0.5f;
        float cur_cy = cur_y + cur_h * 0.5f;
        float content_cy = h * 0.5f - 6.0f * (1.0f - p);

        snapshot.save ();
        snapshot.push_rounded_clip (clip_rect);
        snapshot.translate (Graphene.Point () {
            x = cur_cx,
            y = cur_cy
        });
        snapshot.scale (s, s);
        snapshot.translate (Graphene.Point () {
            x = -w * 0.5f,
            y = -content_cy
        });
        snapshot_child (content_child, snapshot);
        snapshot.pop ();
        snapshot.restore ();
    }
}

public class Dock.WindowDragBatch : GLib.Object {
    public Workspace? source_workspace { get; construct; }
    public uint64[] uids;
    public bool drop_accepted = false;
    public bool was_noop = false;

    public WindowDragBatch (Workspace? source_workspace, uint64[] uids) {
        Object (source_workspace: source_workspace);
        this.uids = uids;
    }

    public bool all_on_workspace (int ws_index) {
        if (uids.length == 0) {
            return true;
        }
        unowned var ws_sys = WindowSystem.get_default ();
        foreach (uint64 uid in uids) {
            var win = ws_sys.find_window (uid);
            if (win != null && win.workspace_index != ws_index) {
                return false;
            }
        }
        return true;
    }
}

private class Dock.SelectionCheckBadge : Gtk.Widget {
    construct {
        width_request = 16;
        height_request = 16;
        halign = Gtk.Align.END;
        valign = Gtk.Align.START;
        margin_top = 4;
        margin_end = 4;
        can_target = false;
        focusable = false;
        add_css_class ("workspace-tile-check");
    }

    public override void snapshot (Gtk.Snapshot snapshot) {
        double w = (double) get_width ();
        double h = (double) get_height ();
        if (w <= 1.0 || h <= 1.0) {
            return;
        }

        double cx = w * 0.5;
        double cy = h * 0.5;
        double r = double.min (w, h) * 0.5 - 0.75;

        var bounds = Graphene.Rect ().init (-2.0f, -2.0f, (float) w + 4.0f, (float) h + 4.0f);
        var cr = snapshot.append_cairo (bounds);

        // Soft grounding shadow
        cr.arc (cx, cy + 0.85, r + 0.25, 0.0, Math.PI * 2.0);
        cr.set_source_rgba (0.0, 0.0, 0.0, 0.28);
        cr.fill ();

        // Matte slate-steel blue gradient fill (#4b78a4 -> #375f87)
        var grad = new Cairo.Pattern.linear (0.0, cy - r, 0.0, cy + r);
        grad.add_color_stop_rgba (0.0, 75.0 / 255.0, 120.0 / 255.0, 164.0 / 255.0, 0.98);
        grad.add_color_stop_rgba (1.0, 55.0 / 255.0, 95.0 / 255.0, 135.0 / 255.0, 0.98);
        cr.arc (cx, cy, r, 0.0, Math.PI * 2.0);
        cr.set_source (grad);
        cr.fill ();

        // Subtle inner top highlight
        cr.arc (cx, cy, double.max (1.0, r - 0.75), Math.PI * 1.12, Math.PI * 1.88);
        cr.set_line_width (0.9);
        cr.set_source_rgba (1.0, 1.0, 1.0, 0.30);
        cr.stroke ();

        // Crisp subtle rim
        cr.arc (cx, cy, r, 0.0, Math.PI * 2.0);
        cr.set_line_width (0.9);
        cr.set_source_rgba (0.0, 0.0, 0.0, 0.36);
        cr.stroke ();

        // Crisp white checkmark
        cr.set_line_width (1.75);
        cr.set_line_cap (Cairo.LineCap.ROUND);
        cr.set_line_join (Cairo.LineJoin.ROUND);
        cr.set_source_rgba (1.0, 1.0, 1.0, 0.96);
        cr.move_to (cx - 3.2, cy + 0.2);
        cr.line_to (cx - 0.85, cy + 2.55);
        cr.line_to (cx + 3.45, cy - 2.35);
        cr.stroke ();
    }
}

private class Dock.BatchDragPaintable : GLib.Object, Gdk.Paintable {
    public const int INTRINSIC_W = 76;
    public const int INTRINSIC_H = 72;
    public const int HOTSPOT_X = 35;
    public const int HOTSPOT_Y = 41;

    private GenericArray<Gdk.Paintable> icons;
    private int total_count;

    public BatchDragPaintable (GenericArray<Gdk.Paintable> icons, int total_count) {
        this.icons = icons;
        this.total_count = total_count;
    }

    public int get_intrinsic_width () {
        return INTRINSIC_W;
    }

    public int get_intrinsic_height () {
        return INTRINSIC_H;
    }

    public double get_intrinsic_aspect_ratio () {
        return (double) INTRINSIC_W / (double) INTRINSIC_H;
    }

    public Gdk.PaintableFlags get_flags () {
        return Gdk.PaintableFlags.STATIC_CONTENTS | Gdk.PaintableFlags.STATIC_SIZE;
    }

    private static void build_pill_path (Cairo.Context cr, double x, double y, double w, double h) {
        double r = h * 0.5;
        cr.new_sub_path ();
        cr.arc (x + w - r, y + r, r, -Math.PI * 0.5, Math.PI * 0.5);
        cr.arc (x + r, y + r, r, Math.PI * 0.5, Math.PI * 1.5);
        cr.close_path ();
    }

    public void snapshot (Gdk.Snapshot gdk_snapshot, double width, double height) {
        var snapshot = gdk_snapshot as Gtk.Snapshot;
        if (snapshot == null || width <= 1.0 || height <= 1.0) {
            return;
        }

        snapshot.save ();
        if (Math.fabs (width - (double) INTRINSIC_W) > 0.5 || Math.fabs (height - (double) INTRINSIC_H) > 0.5) {
            snapshot.scale ((float) (width / (double) INTRINSIC_W), (float) (height / (double) INTRINSIC_H));
        }

        uint n = uint.min (icons.length, 3);
        Gsk.Shadow icon_shadow = {
            { 0.0f, 0.0f, 0.0f, 0.32f },
            0.0f,
            2.0f,
            4.0f
        };
        Gsk.Shadow[] shadows = { icon_shadow };

        // Render stacked icons back-to-front (index 0 is frontmost grabbed icon)
        for (int idx = (int) n - 1; idx >= 0; idx--) {
            float icon_sz;
            float cx;
            float cy;
            float angle_deg;
            double alpha;

            if (idx == 2) {
                icon_sz = 40.0f;
                cx = 27.0f;
                cy = 29.0f;
                angle_deg = -7.0f;
                alpha = 0.88;
            } else if (idx == 1) {
                icon_sz = 42.0f;
                cx = 44.0f;
                cy = 33.0f;
                angle_deg = 6.0f;
                alpha = 0.94;
            } else {
                icon_sz = 44.0f;
                cx = (float) HOTSPOT_X;
                cy = (float) HOTSPOT_Y;
                angle_deg = 0.0f;
                alpha = 1.0;
            }

            snapshot.save ();
            if (alpha < 0.999) {
                snapshot.push_opacity (alpha);
            }
            snapshot.translate (Graphene.Point () { x = cx, y = cy });
            if (Math.fabs (angle_deg) > 0.01) {
                snapshot.rotate (angle_deg);
            }
            snapshot.translate (Graphene.Point () { x = -icon_sz * 0.5f, y = -icon_sz * 0.5f });
            snapshot.push_shadow (shadows);
            icons[idx].snapshot (snapshot, (double) icon_sz, (double) icon_sz);
            snapshot.pop ();
            if (alpha < 0.999) {
                snapshot.pop ();
            }
            snapshot.restore ();
        }

        // Draw matte steel-blue numeric count badge at bottom-right
        if (total_count > 1) {
            var bounds = Graphene.Rect ().init (0.0f, 0.0f, (float) INTRINSIC_W, (float) INTRINSIC_H);
            var cr = snapshot.append_cairo (bounds);

            string badge_text = "%d".printf (total_count);
            cr.select_font_face ("Sans", Cairo.FontSlant.NORMAL, Cairo.FontWeight.BOLD);
            cr.set_font_size (11.5);
            Cairo.TextExtents ext;
            cr.text_extents (badge_text, out ext);

            double bh = 20.0;
            double bw = (badge_text.length >= 2) ? double.max (24.0, Math.ceil (ext.width) + 11.0) : 20.0;
            double bx = double.min ((double) INTRINSIC_W - bw - 3.0, 58.0 - bw * 0.5);
            double by = 54.0 - bh * 0.5;

            // Grounding shadow
            build_pill_path (cr, bx, by + 1.2, bw, bh);
            cr.set_source_rgba (0.0, 0.0, 0.0, 0.34);
            cr.fill ();

            // Matte steel-blue fill (#4b78a4 -> #345b82)
            var grad = new Cairo.Pattern.linear (0.0, by, 0.0, by + bh);
            grad.add_color_stop_rgba (0.0, 75.0 / 255.0, 120.0 / 255.0, 164.0 / 255.0, 0.99);
            grad.add_color_stop_rgba (1.0, 52.0 / 255.0, 91.0 / 255.0, 130.0 / 255.0, 0.99);
            build_pill_path (cr, bx, by, bw, bh);
            cr.set_source (grad);
            cr.fill ();

            // Subtle inner highlight
            build_pill_path (cr, bx + 1.0, by + 1.0, double.max (2.0, bw - 2.0), double.max (2.0, bh - 2.0));
            cr.set_line_width (0.9);
            cr.set_source_rgba (1.0, 1.0, 1.0, 0.26);
            cr.stroke ();

            // Crisp outer border
            build_pill_path (cr, bx + 0.45, by + 0.45, bw - 0.9, bh - 0.9);
            cr.set_line_width (0.95);
            cr.set_source_rgba (0.0, 0.0, 0.0, 0.42);
            cr.stroke ();

            // Centered bold white count
            double tx = bx + (bw - ext.width) * 0.5 - ext.x_bearing;
            double ty = by + (bh - ext.height) * 0.5 - ext.y_bearing;
            cr.set_source_rgba (0.0, 0.0, 0.0, 0.25);
            cr.move_to (tx, ty + 0.6);
            cr.show_text (badge_text);
            cr.set_source_rgba (1.0, 1.0, 1.0, 0.98);
            cr.move_to (tx, ty);
            cr.show_text (badge_text);
        }

        snapshot.restore ();
    }
}

public class Dock.WorkspaceGridPopover : Gtk.Popover {
    public static unowned WorkspaceGridPopover? active_popover { get; private set; default = null; }

    public Workspace workspace { get; construct; }
    public bool is_dragging_out { get { return dragging_out; } }

    public signal void morph_state_changed (bool expanded);

    private static GLib.Settings? dock_settings = null;

    // Must match popover.workspace-grid-popover > contents padding & .workspace-grid-card border-radius
    // Used only for the pre-popup initial arm call; dynamic card_bg.compute_bounds() overrides if ever different.
    private const uint CONTENTS_PAD_LEFT = 20;
    private const uint CONTENTS_PAD_RIGHT = 20;
    private const uint CONTENTS_PAD_TOP = 20;
    private const uint CONTENTS_PAD_BOTTOM = 16;
    private const uint CARD_BORDER_RADIUS = 12;
    // Tuck blur 1 logical px inward so fractional scaling (e.g. 1.25x clamp_to_pixel) never bleeds past @borders
    private const uint BLUR_INWARD_TUCK = 1;

    private WorkspaceMorphBin morph_bin;
    private Gtk.Box card_bg;
    private Gtk.Box root_box;
    private Gtk.Image empty_icon;
    private Gtk.FlowBox flow_box;
    private Gtk.ScrolledWindow scrolled;
    private GenericArray<Gtk.Label> tile_labels = new GenericArray<Gtk.Label> ();
    private GenericArray<uint64?> tile_uids = new GenericArray<uint64?> ();
    private GenericArray<Gtk.Overlay> tile_wraps = new GenericArray<Gtk.Overlay> ();
    private GenericArray<Gtk.Box> tile_boxes = new GenericArray<Gtk.Box> ();

    private GenericArray<uint64?> selected_uids = new GenericArray<uint64?> ();
    private uint64 selection_anchor_uid = 0;
    private uint64 last_plain_click_uid = 0;
    private int64 last_plain_click_time_us = 0;
    private uint64[] active_drag_uids = {};
    private WindowDragBatch? active_drag_batch = null;
    private Gdk.ModifierType live_modifiers = 0;
    private bool close_if_emptied_after_move = false;
    private uint close_if_emptied_timeout_id = 0;
    private bool rebuilding = false;
    private Gtk.EventControllerFocus focus_ctrl;

    private bool dragging_out = false;
    private bool drag_left_popover = false;
    private bool pointer_over_popover = false;
    private bool pending_rebuild = false;
    private bool blur_armed_by_me = false;
    private bool has_measured_blur_insets = false;
    private uint measured_blur_left = 0;
    private uint measured_blur_right = 0;
    private uint measured_blur_top = 0;
    private uint measured_blur_bottom = 0;
    private uint measured_blur_radius = 0;
    private bool has_sent_blur_insets = false;
    private uint sent_blur_left = 0;
    private uint sent_blur_right = 0;
    private uint sent_blur_top = 0;
    private uint sent_blur_bottom = 0;
    private uint sent_blur_radius = 0;
    private uint64 focused_uid_at_open = 0;
    private int extra_bottom_margin = 62;

    private ulong items_changed_id = 0;
    private ulong active_ws_id = 0;
    private ulong win_changed_id = 0;
    private ulong dismiss_popovers_id = 0;
    private ulong icon_size_id = 0;
    private ulong surface_layout_id = 0;
    private unowned Gdk.Surface? connected_surface = null;

    static construct {
        dock_settings = new GLib.Settings ("io.elementary.dock");
    }

    public WorkspaceGridPopover (Workspace workspace) {
        Object (workspace: workspace);
    }

    public static void close_active (WorkspaceGridPopover? except = null) {
        if (active_popover != null && active_popover != except) {
            active_popover.close_grid_animated ();
        }
    }

    public static void dismiss_on_focus_loss () {
        if (active_popover != null && active_popover.visible && !active_popover.dragging_out) {
            active_popover.close_grid_animated ();
        }
    }

    construct {
        position = Gtk.PositionType.TOP;
        autohide = false;
        has_arrow = false;
        can_focus = true;
        add_css_class ("workspace-grid-popover");

        card_bg = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            can_target = false,
            focusable = false
        };
        card_bg.add_css_class ("workspace-grid-card");

        var arrow_widget = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            halign = Gtk.Align.START,
            valign = Gtk.Align.START,
            width_request = 14,
            height_request = 14,
            can_target = false,
            focusable = false
        };
        arrow_widget.add_css_class ("workspace-grid-arrow");

        root_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        root_box.add_css_class ("workspace-grid-content");

        flow_box = new Gtk.FlowBox () {
            halign = Gtk.Align.CENTER,
            min_children_per_line = 2,
            max_children_per_line = 4,
            column_spacing = 8,
            row_spacing = 8,
            homogeneous = true,
            selection_mode = Gtk.SelectionMode.NONE,
            activate_on_single_click = false
        };
        flow_box.add_css_class ("workspace-grid-flowbox");

        scrolled = new Gtk.ScrolledWindow () {
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            vscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
            propagate_natural_width = true,
            propagate_natural_height = true,
            max_content_height = 360,
            child = flow_box
        };

        empty_icon = new Gtk.Image.from_icon_name ("window-new-symbolic") {
            pixel_size = 32,
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
            width_request = 72,
            height_request = 60
        };
        empty_icon.add_css_class ("workspace-grid-empty");

        root_box.append (scrolled);
        root_box.append (empty_icon);

        var bg_click = new Gtk.GestureClick () {
            button = Gdk.BUTTON_PRIMARY
        };
        bg_click.released.connect ((n_press, x, y) => {
            if (dragging_out || morph_bin.is_closing () || selected_uids.length == 0) {
                return;
            }
            if (!is_point_over_tile (x, y)) {
                clear_selection ();
                bg_click.set_state (Gtk.EventSequenceState.CLAIMED);
            }
        });
        root_box.add_controller (bg_click);

        var drop_motion = new Gtk.DropControllerMotion ();
        drop_motion.enter.connect (() => {
            pointer_over_popover = true;
            drag_left_popover = false;
        });
        drop_motion.leave.connect (() => {
            pointer_over_popover = false;
            if (dragging_out) {
                drag_left_popover = true;
            }
        });
        root_box.add_controller (drop_motion);

        morph_bin = new WorkspaceMorphBin (card_bg, arrow_widget, root_box);
        morph_bin.progress_changed.connect (update_tile_label_opacity);
        morph_bin.close_animation_finished.connect (() => {
            morph_state_changed (false);
            if (visible) {
                popdown ();
            }
        });

        update_anchor_metrics ();
        icon_size_id = dock_settings.changed["icon-size"].connect (update_anchor_metrics);

        child = morph_bin;

        map.connect (connect_surface_input_region);
        unmap.connect (disconnect_surface_input_region);

        var key_ctrl = new Gtk.EventControllerKey () {
            propagation_phase = Gtk.PropagationPhase.CAPTURE
        };
        key_ctrl.modifiers.connect ((state) => {
            live_modifiers = state;
            sync_main_window_modifiers (live_modifiers);
            return false;
        });
        key_ctrl.key_pressed.connect ((keyval, keycode, state) => {
            live_modifiers = state | modifier_mask_for_keyval (keyval);
            sync_main_window_modifiers (live_modifiers);
            if (keyval == Gdk.Key.Escape) {
                return handle_escape_key ();
            }
            if (keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter || keyval == Gdk.Key.ISO_Enter) {
                if ((state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK | Gdk.ModifierType.SUPER_MASK)) == 0) {
                    return handle_activate_key ();
                }
            }
            return false;
        });
        key_ctrl.key_released.connect ((keyval, keycode, state) => {
            live_modifiers = state & ~modifier_mask_for_keyval (keyval);
            sync_main_window_modifiers (live_modifiers);
        });
        ((Gtk.Widget) this).add_controller (key_ctrl);

        focus_ctrl = new Gtk.EventControllerFocus ();
        focus_ctrl.leave.connect (() => {
            if (rebuilding) {
                return;
            }
            live_modifiers = 0;
            if (!dragging_out && visible && !morph_bin.is_closing ()) {
                close_grid_animated ();
            }
        });
        ((Gtk.Widget) this).add_controller (focus_ctrl);

        closed.connect (() => {
            morph_bin.reset_immediate ();
            dragging_out = false;
            drag_left_popover = false;
            pointer_over_popover = false;
            pending_rebuild = false;
            live_modifiers = 0;
            cancel_close_if_emptied_timer ();
            set_batch_dragging_visuals (false);
            active_drag_uids = {};
            active_drag_batch = null;
            clear_selection ();
            remove_css_class ("dragging-out");
            disarm_blur_if_owner ();
            if (active_popover == this) {
                active_popover = null;
            }
            morph_state_changed (false);
        });

        items_changed_id = workspace.windows.items_changed.connect (() => {
            if (dragging_out) {
                pending_rebuild = true;
                return;
            }
            if (visible && !morph_bin.is_closing ()) {
                if (close_if_emptied_after_move && workspace.windows.get_n_items () == 0) {
                    cancel_close_if_emptied_timer ();
                    clear_selection ();
                    close_grid_animated ();
                    return;
                }
                rebuild ();
            }
        });

        unowned var ws_sys = WindowSystem.get_default ();
        active_ws_id = ws_sys.notify["active-workspace"].connect (() => {
            if (visible && !dragging_out && !morph_bin.is_closing ()) {
                close_grid_animated ();
            }
        });
        dismiss_popovers_id = ws_sys.dock_dismiss_popovers.connect (() => {
            if (visible && !dragging_out && !morph_bin.is_closing ()) {
                close_grid_animated ();
            }
        });
        win_changed_id = ws_sys.notify["windows"].connect (() => {
            if (!visible || dragging_out || morph_bin.is_closing ()) {
                return;
            }
            uint64 now_focused = get_current_focused_uid ();
            if (close_if_emptied_after_move) {
                focused_uid_at_open = now_focused;
                return;
            }
            if (now_focused != 0 && now_focused != focused_uid_at_open) {
                focused_uid_at_open = now_focused;
                close_grid_animated ();
            }
        });
    }

    ~WorkspaceGridPopover () {
        cleanup ();
    }

    public void cleanup () {
        cancel_close_if_emptied_timer ();
        if (morph_bin != null) {
            morph_bin.stop_tick ();
        }
        disarm_blur_if_owner ();
        if (active_popover == this) {
            active_popover = null;
        }
        if (items_changed_id != 0) {
            if (SignalHandler.is_connected (workspace.windows, items_changed_id)) {
                SignalHandler.disconnect (workspace.windows, items_changed_id);
            }
            items_changed_id = 0;
        }
        unowned var ws_sys = WindowSystem.get_default ();
        if (active_ws_id != 0) {
            if (SignalHandler.is_connected (ws_sys, active_ws_id)) {
                SignalHandler.disconnect (ws_sys, active_ws_id);
            }
            active_ws_id = 0;
        }
        if (dismiss_popovers_id != 0) {
            if (SignalHandler.is_connected (ws_sys, dismiss_popovers_id)) {
                SignalHandler.disconnect (ws_sys, dismiss_popovers_id);
            }
            dismiss_popovers_id = 0;
        }
        if (win_changed_id != 0) {
            if (SignalHandler.is_connected (ws_sys, win_changed_id)) {
                SignalHandler.disconnect (ws_sys, win_changed_id);
            }
            win_changed_id = 0;
        }
        if (icon_size_id != 0 && dock_settings != null) {
            if (SignalHandler.is_connected (dock_settings, icon_size_id)) {
                SignalHandler.disconnect (dock_settings, icon_size_id);
            }
            icon_size_id = 0;
        }
        disconnect_surface_input_region ();
    }

    private void update_anchor_metrics () {
        int icon_sz = dock_settings.get_int ("icon-size");
        // Extend popover surface downward to fully cover the 48x48 Dock folder square
        // so the baton-pass morph starts/ends directly over the square with zero clipping,
        // while keeping the card resting 12px above the WorkspaceIconGroup top.
        extra_bottom_margin = icon_sz + 14;
        has_measured_blur_insets = false;
        set_offset (0, icon_sz + 10);
        if (morph_bin != null) {
            morph_bin.anchor_size = (float) icon_sz;
            morph_bin.morph_travel_y = (float) (icon_sz + 18);
            morph_bin.margin_bottom = extra_bottom_margin;
        }
    }

    public override void size_allocate (int width, int height, int baseline) {
        base.size_allocate (width, height, baseline);
        if (connected_surface != null) {
            int sw = connected_surface.get_width ();
            int sh = connected_surface.get_height ();
            if (sw > 0 && sh > 0) {
                apply_surface_input_region (connected_surface, sw, sh);
            }
        }
        sync_blur_insets_from_layout (0, 0);
    }

    private void connect_surface_input_region () {
        disconnect_surface_input_region ();
        unowned var surface = get_surface ();
        if (surface == null) {
            return;
        }
        connected_surface = surface;
        surface_layout_id = surface.layout.connect ((surf, width, height) => {
            apply_surface_input_region (surf, width, height);
            sync_blur_insets_from_layout (width, height);
        });
        int w = surface.get_width ();
        int h = surface.get_height ();
        if (w > 0 && h > 0) {
            apply_surface_input_region (surface, w, h);
            sync_blur_insets_from_layout (w, h);
        }
    }

    private void disconnect_surface_input_region () {
        if (connected_surface != null && surface_layout_id != 0) {
            if (SignalHandler.is_connected (connected_surface, surface_layout_id)) {
                SignalHandler.disconnect (connected_surface, surface_layout_id);
            }
        }
        surface_layout_id = 0;
        connected_surface = null;
    }

    private void apply_surface_input_region (Gdk.Surface surface, int width, int height) {
        // Restrict popover pointer/DnD input strictly to the measured glass card (+ pointer arrow)
        // so transparent padding & Dock bar / folder squares below remain 100% click-through!
        Graphene.Rect card_rect = {};
        if (card_bg != null && get_realized () &&
            card_bg.compute_bounds (this, out card_rect) &&
            card_rect.size.width > 1.0f && card_rect.size.height > 1.0f
        ) {
            double tx = 0.0;
            double ty = 0.0;
            get_surface_transform (out tx, out ty);

            int rx = ((int) Math.floor (tx + card_rect.origin.x)).clamp (0, int.max (0, width - 1));
            int ry = ((int) Math.floor (ty + card_rect.origin.y)).clamp (0, int.max (0, height - 1));
            int rw = ((int) Math.ceil (card_rect.size.width)).clamp (1, int.max (1, width - rx));
            int rh = ((int) Math.ceil (card_rect.size.height)).clamp (1, int.max (1, height - ry));

            var region = new Cairo.Region.rectangle ({ rx, ry, rw, rh });

            int arrow_w = 20;
            int arrow_h = 10;
            int arrow_x = (rx + rw / 2 - arrow_w / 2).clamp (0, int.max (0, width - 1));
            int arrow_y = (ry + rh).clamp (0, int.max (0, height - 1));
            int clamped_aw = arrow_w.clamp (1, int.max (1, width - arrow_x));
            int clamped_ah = arrow_h.clamp (0, int.max (0, height - arrow_y));
            if (clamped_ah > 0) {
                region.union_rectangle ({ arrow_x, arrow_y, clamped_aw, clamped_ah });
            }

            surface.set_input_region (region);
            return;
        }

        int input_h = int.max (1, height - extra_bottom_margin - 4);
        surface.set_input_region (new Cairo.Region.rectangle ({ 0, 0, width, input_h }));
    }

    private void update_tile_label_opacity (double p) {
        double label_alpha = ((p - 0.45) / 0.55).clamp (0.0, 1.0);
        for (uint i = 0; i < tile_labels.length; i++) {
            tile_labels[i].opacity = label_alpha;
        }
    }

    private static uint64 get_current_focused_uid () {
        unowned var windows = WindowSystem.get_default ().windows;
        for (uint i = 0; i < windows.length; i++) {
            var w = windows[i];
            if (w.has_focus) {
                return w.uid;
            }
        }
        return 0;
    }

    public void toggle_grid () {
        if (visible && !morph_bin.is_closing ()) {
            close_grid_animated ();
        } else {
            open_grid ();
        }
    }

    private bool is_transparency_reduced () {
        var root_widget = get_root () as Gtk.Widget;
        return root_widget != null && root_widget.has_css_class ("reduce-transparency");
    }

    private void disarm_blur_if_owner () {
        has_sent_blur_insets = false;
        if (!blur_armed_by_me) {
            return;
        }
        blur_armed_by_me = false;
        if (active_popover == null || active_popover == this) {
            WindowSystem.get_default ().set_dock_popover_blur.begin (false, 0, 0, 0, 0, 0);
        }
    }

    private bool measure_card_blur_insets (
        int surface_width,
        int surface_height,
        out uint left,
        out uint right,
        out uint top,
        out uint bottom,
        out uint clip_radius
    ) {
        left = 0;
        right = 0;
        top = 0;
        bottom = 0;
        clip_radius = CARD_BORDER_RADIUS - BLUR_INWARD_TUCK;

        if (card_bg == null || !get_realized ()) {
            return false;
        }

        Graphene.Rect card_rect;
        if (!card_bg.compute_bounds (this, out card_rect)) {
            return false;
        }

        if (card_rect.size.width <= 1.0f || card_rect.size.height <= 1.0f) {
            return false;
        }

        double tx = 0.0;
        double ty = 0.0;
        get_surface_transform (out tx, out ty);

        double surf_w = (double) surface_width;
        double surf_h = (double) surface_height;
        if (surf_w <= 1.0 || surf_h <= 1.0) {
            int alloc_w = get_width ();
            int alloc_h = get_height ();
            unowned var surface = get_surface ();
            if (surface != null && surface.get_width () > 0 && surface.get_height () > 0) {
                int sw = surface.get_width ();
                int sh = surface.get_height ();
                // Only trust surface dimensions when synchronized with widget allocation
                if (alloc_w <= 1 || (Math.fabs ((double) sw - ((double) alloc_w + tx * 2.0)) <= 2.0 &&
                                     Math.fabs ((double) sh - ((double) alloc_h + ty * 2.0)) <= 2.0)) {
                    surf_w = (double) sw;
                    surf_h = (double) sh;
                } else {
                    surf_w = (double) alloc_w + tx * 2.0;
                    surf_h = (double) alloc_h + ty * 2.0;
                }
            } else {
                surf_w = (double) alloc_w + tx * 2.0;
                surf_h = (double) alloc_h + ty * 2.0;
            }
        }

        if (surf_w <= 1.0 || surf_h <= 1.0) {
            return false;
        }

        double card_left = tx + card_rect.origin.x;
        double card_top = ty + card_rect.origin.y;
        double card_right = card_left + card_rect.size.width;
        double card_bottom = card_top + card_rect.size.height;

        int raw_left = (int) Math.ceil (card_left) + (int) BLUR_INWARD_TUCK;
        int raw_top = (int) Math.ceil (card_top) + (int) BLUR_INWARD_TUCK;
        int raw_right = (int) Math.ceil (surf_w - card_right) + (int) BLUR_INWARD_TUCK;
        int raw_bottom = (int) Math.ceil (surf_h - card_bottom) + (int) BLUR_INWARD_TUCK;

        if (raw_left < 0) raw_left = 0;
        if (raw_top < 0) raw_top = 0;
        if (raw_right < 0) raw_right = 0;
        if (raw_bottom < 0) raw_bottom = 0;

        if (raw_left + raw_right >= (int) surf_w || raw_top + raw_bottom >= (int) surf_h) {
            return false;
        }

        left = (uint) raw_left;
        right = (uint) raw_right;
        top = (uint) raw_top;
        bottom = (uint) raw_bottom;
        return true;
    }

    private void send_blur_insets (uint left, uint right, uint top, uint bottom, uint clip_radius, bool force) {
        if (!force && has_sent_blur_insets &&
            sent_blur_left == left &&
            sent_blur_right == right &&
            sent_blur_top == top &&
            sent_blur_bottom == bottom &&
            sent_blur_radius == clip_radius) {
            return;
        }

        has_sent_blur_insets = true;
        sent_blur_left = left;
        sent_blur_right = right;
        sent_blur_top = top;
        sent_blur_bottom = bottom;
        sent_blur_radius = clip_radius;

        debug (
            "WorkspaceGridPopover: SetDockPopoverBlur(true, l=%u, r=%u, t=%u, b=%u, radius=%u)",
            left, right, top, bottom, clip_radius
        );
        WindowSystem.get_default ().set_dock_popover_blur.begin (true, left, right, top, bottom, clip_radius);
    }

    private void sync_blur_insets_from_layout (int surface_width, int surface_height) {
        if (!visible || !blur_armed_by_me || morph_bin.is_closing () || is_transparency_reduced ()) {
            return;
        }

        uint left, right, top, bottom, clip_radius;
        if (!measure_card_blur_insets (surface_width, surface_height, out left, out right, out top, out bottom, out clip_radius)) {
            return;
        }

        has_measured_blur_insets = true;
        measured_blur_left = left;
        measured_blur_right = right;
        measured_blur_top = top;
        measured_blur_bottom = bottom;
        measured_blur_radius = clip_radius;

        send_blur_insets (left, right, top, bottom, clip_radius, false);
    }

    public void open_grid () {
        var prev = active_popover;
        active_popover = this;
        if (prev != null && prev != this) {
            prev.close_grid_animated ();
        }

        dragging_out = false;
        remove_css_class ("dragging-out");
        cancel_close_if_emptied_timer ();
        active_drag_uids = {};
        active_drag_batch = null;
        clear_selection ();
        var main_win = get_root () as MainWindow;
        live_modifiers = (main_win != null) ? main_win.live_modifiers : 0;
        focused_uid_at_open = get_current_focused_uid ();

        rebuild ();
        morph_bin.prepare_open ();

        morph_state_changed (true);

        if (!is_transparency_reduced ()) {
            blur_armed_by_me = true;
            uint init_left, init_right, init_top, init_bottom, init_radius;
            if (measure_card_blur_insets (0, 0, out init_left, out init_right, out init_top, out init_bottom, out init_radius)) {
                has_measured_blur_insets = true;
                measured_blur_left = init_left;
                measured_blur_right = init_right;
                measured_blur_top = init_top;
                measured_blur_bottom = init_bottom;
                measured_blur_radius = init_radius;
            } else if (has_measured_blur_insets) {
                init_left = measured_blur_left;
                init_right = measured_blur_right;
                init_top = measured_blur_top;
                init_bottom = measured_blur_bottom;
                init_radius = measured_blur_radius;
            } else {
                init_left = CONTENTS_PAD_LEFT + BLUR_INWARD_TUCK;
                init_right = CONTENTS_PAD_RIGHT + BLUR_INWARD_TUCK;
                init_top = CONTENTS_PAD_TOP + BLUR_INWARD_TUCK;
                init_bottom = CONTENTS_PAD_BOTTOM + (uint) extra_bottom_margin + BLUR_INWARD_TUCK;
                init_radius = CARD_BORDER_RADIUS - BLUR_INWARD_TUCK;
            }
            send_blur_insets (init_left, init_right, init_top, init_bottom, init_radius, true);
        } else {
            blur_armed_by_me = false;
            has_sent_blur_insets = false;
            WindowSystem.get_default ().set_dock_popover_blur.begin (false, 0, 0, 0, 0, 0);
        }

        if (!visible) {
            popup ();
        }

        Idle.add_once (() => {
            if (visible && !morph_bin.is_closing ()) {
                sync_blur_insets_from_layout (0, 0);
                grab_focus ();
            }
        });
    }

    public void close_grid_animated () {
        if (!visible) {
            disarm_blur_if_owner ();
            if (active_popover == this) {
                active_popover = null;
            }
            morph_state_changed (false);
            return;
        }
        if (morph_bin.is_closing ()) {
            return;
        }

        disarm_blur_if_owner ();
        // Keep the original Dock square hidden (opacity: 0) until the close morph lands back onto it!
        morph_bin.start_close ();
    }

    public void close_grid_immediate () {
        disarm_blur_if_owner ();
        morph_bin.reset_immediate ();
        morph_state_changed (false);
        if (active_popover == this) {
            active_popover = null;
        }
        if (visible) {
            popdown ();
        }
    }

    private static bool is_zh_locale () {
        foreach (var lang in Intl.get_language_names ()) {
            if (lang.has_prefix ("zh")) {
                return true;
            }
            if (lang.has_prefix ("en") || lang == "C") {
                break;
            }
        }
        return false;
    }

    private static Gdk.ModifierType modifier_mask_for_keyval (uint keyval) {
        switch (keyval) {
            case Gdk.Key.Control_L:
            case Gdk.Key.Control_R:
                return Gdk.ModifierType.CONTROL_MASK;
            case Gdk.Key.Shift_L:
            case Gdk.Key.Shift_R:
                return Gdk.ModifierType.SHIFT_MASK;
            case Gdk.Key.Alt_L:
            case Gdk.Key.Alt_R:
            case Gdk.Key.Meta_L:
            case Gdk.Key.Meta_R:
                return Gdk.ModifierType.ALT_MASK;
            default:
                return 0;
        }
    }

    private void sync_main_window_modifiers (Gdk.ModifierType state) {
        var main_win = get_root () as MainWindow;
        if (main_win != null) {
            main_win.sync_live_modifiers (state);
        }
    }

    private Gdk.ModifierType query_current_modifiers (Gtk.EventController? controller = null) {
        Gdk.ModifierType state = live_modifiers;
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

    public bool handle_escape_key () {
        if (!visible || morph_bin.is_closing ()) {
            return false;
        }
        if (selected_uids.length > 0) {
            clear_selection ();
            return true;
        }
        close_grid_animated ();
        return true;
    }

    public bool handle_activate_key () {
        if (!visible || dragging_out || morph_bin.is_closing () || selected_uids.length == 0) {
            return false;
        }
        uint64 target_uid = 0;
        if (selection_anchor_uid != 0 && is_uid_selected (selection_anchor_uid) && find_tile_index (selection_anchor_uid) >= 0) {
            target_uid = selection_anchor_uid;
        } else {
            for (uint i = 0; i < selected_uids.length; i++) {
                uint64 u = selected_uids[i];
                if (u != 0 && find_tile_index (u) >= 0) {
                    target_uid = u;
                    break;
                }
            }
        }
        if (target_uid == 0) {
            return false;
        }
        activate_window_tile (target_uid);
        return true;
    }

    private bool is_point_over_tile (double x, double y) {
        var picked = root_box.pick (x, y, Gtk.PickFlags.DEFAULT);
        for (Gtk.Widget? cur = picked; cur != null && cur != root_box; cur = cur.get_parent ()) {
            if (cur.has_css_class ("workspace-window-tile") || cur.has_css_class ("workspace-window-tile-wrap")) {
                return true;
            }
        }
        return false;
    }

    private void cancel_close_if_emptied_timer () {
        close_if_emptied_after_move = false;
        if (close_if_emptied_timeout_id != 0) {
            Source.remove (close_if_emptied_timeout_id);
            close_if_emptied_timeout_id = 0;
        }
    }

    private void arm_close_if_emptied_window () {
        cancel_close_if_emptied_timer ();
        close_if_emptied_after_move = true;
        close_if_emptied_timeout_id = Timeout.add (650, () => {
            close_if_emptied_timeout_id = 0;
            close_if_emptied_after_move = false;
            return Source.REMOVE;
        });
    }

    private bool is_uid_selected (uint64 uid) {
        for (uint i = 0; i < selected_uids.length; i++) {
            uint64 u = selected_uids[i];
            if (u == uid) {
                return true;
            }
        }
        return false;
    }

    private void add_uid_to_selection (uint64 uid) {
        if (uid == 0 || is_uid_selected (uid)) {
            return;
        }
        selected_uids.add (uid);
    }

    private void remove_uid_from_selection (uint64 uid) {
        for (uint i = 0; i < selected_uids.length; i++) {
            uint64 u = selected_uids[i];
            if (u == uid) {
                selected_uids.remove_index (i);
                return;
            }
        }
    }

    private static int64 get_double_click_time_us () {
        unowned var settings = Gtk.Settings.get_default ();
        int ms = (settings != null) ? settings.gtk_double_click_time : 400;
        return (int64) ms.clamp (200, 1000) * 1000;
    }

    private bool is_within_double_click_window (uint64 uid) {
        if (uid == 0 || last_plain_click_uid != uid || last_plain_click_time_us == 0) {
            return false;
        }
        int64 elapsed_us = GLib.get_monotonic_time () - last_plain_click_time_us;
        return elapsed_us >= 0 && elapsed_us <= get_double_click_time_us ();
    }

    private void record_plain_click (uint64 uid) {
        last_plain_click_uid = uid;
        last_plain_click_time_us = GLib.get_monotonic_time ();
    }

    private void reset_double_click_tracking () {
        last_plain_click_uid = 0;
        last_plain_click_time_us = 0;
    }

    private void activate_window_tile (uint64 uid) {
        if (uid == 0 || morph_bin.is_closing ()) {
            return;
        }
        reset_double_click_tracking ();
        clear_selection ();
        close_grid_animated ();
        WindowSystem.get_default ().focus_window.begin (uid);
    }

    private void clear_selection () {
        reset_double_click_tracking ();
        selected_uids.length = 0;
        selection_anchor_uid = 0;
        update_selection_visuals ();
    }

    private void select_single_uid (uint64 uid) {
        selected_uids.length = 0;
        if (uid != 0) {
            selected_uids.add (uid);
        }
        selection_anchor_uid = uid;
        update_selection_visuals ();
    }

    private void toggle_uid_selection (uint64 uid) {
        if (is_uid_selected (uid)) {
            remove_uid_from_selection (uid);
        } else {
            add_uid_to_selection (uid);
        }
        selection_anchor_uid = uid;
        update_selection_visuals ();
    }

    private int find_tile_index (uint64 uid) {
        if (uid == 0) {
            return -1;
        }
        for (uint i = 0; i < tile_uids.length; i++) {
            uint64 u = tile_uids[i];
            if (u == uid) {
                return (int) i;
            }
        }
        return -1;
    }

    private int resolve_default_anchor_index () {
        uint n = workspace.windows.get_n_items ();
        for (uint i = 0; i < n && i < tile_uids.length; i++) {
            var win = (Dock.Window) workspace.windows.get_item (i);
            if (win.has_focus) {
                return (int) i;
            }
        }
        return (tile_uids.length > 0) ? 0 : -1;
    }

    private void select_range_to (uint64 target_uid, bool additive) {
        int target_idx = find_tile_index (target_uid);
        if (target_idx < 0) {
            return;
        }

        int anchor_idx = find_tile_index (selection_anchor_uid);
        if (anchor_idx < 0) {
            anchor_idx = resolve_default_anchor_index ();
            if (anchor_idx < 0) {
                anchor_idx = target_idx;
            }
            uint64 resolved_anchor = tile_uids[(uint) anchor_idx];
            selection_anchor_uid = resolved_anchor;
        }

        uint start_i = (uint) int.min (anchor_idx, target_idx);
        uint end_i = (uint) int.max (anchor_idx, target_idx);

        if (!additive) {
            selected_uids.length = 0;
        }
        for (uint i = start_i; i <= end_i && i < tile_uids.length; i++) {
            uint64 u = tile_uids[i];
            add_uid_to_selection (u);
        }
        update_selection_visuals ();
    }

    private void prune_selection_to_workspace () {
        if (selected_uids.length == 0 && selection_anchor_uid == 0) {
            return;
        }
        uint n = workspace.windows.get_n_items ();
        bool anchor_exists = false;
        var kept = new GenericArray<uint64?> ();

        for (uint i = 0; i < selected_uids.length; i++) {
            uint64 sel_uid = selected_uids[i];
            for (uint j = 0; j < n; j++) {
                var w = (Dock.Window) workspace.windows.get_item (j);
                if (w.uid == sel_uid) {
                    kept.add (sel_uid);
                    break;
                }
            }
        }

        if (selection_anchor_uid != 0) {
            for (uint j = 0; j < n; j++) {
                var w = (Dock.Window) workspace.windows.get_item (j);
                if (w.uid == selection_anchor_uid) {
                    anchor_exists = true;
                    break;
                }
            }
        }

        selected_uids = kept;
        if (!anchor_exists) {
            selection_anchor_uid = 0;
        }
    }

    private void update_selection_visuals () {
        for (uint i = 0; i < tile_uids.length && i < tile_wraps.length && i < tile_boxes.length; i++) {
            uint64 uid = tile_uids[i];
            bool sel = is_uid_selected (uid);
            if (sel) {
                tile_wraps[i].add_css_class ("selected");
                tile_boxes[i].add_css_class ("selected");
            } else {
                tile_wraps[i].remove_css_class ("selected");
                tile_boxes[i].remove_css_class ("selected");
            }
        }
    }

    private void set_batch_dragging_visuals (bool active) {
        for (uint i = 0; i < tile_uids.length && i < tile_wraps.length; i++) {
            if (!active) {
                tile_wraps[i].remove_css_class ("batch-dragging");
                continue;
            }
            uint64 uid = tile_uids[i];
            bool in_batch = false;
            foreach (uint64 drag_uid in active_drag_uids) {
                if (drag_uid == uid) {
                    in_batch = true;
                    break;
                }
            }
            if (in_batch) {
                tile_wraps[i].add_css_class ("batch-dragging");
            } else {
                tile_wraps[i].remove_css_class ("batch-dragging");
            }
        }
    }

    private uint64[] collect_ordered_selected_uids (uint64 fallback_uid) {
        var ordered = new GenericArray<uint64?> ();
        uint n = workspace.windows.get_n_items ();
        for (uint i = 0; i < n; i++) {
            var w = (Dock.Window) workspace.windows.get_item (i);
            if (is_uid_selected (w.uid)) {
                ordered.add (w.uid);
            }
        }
        if (ordered.length == 0 && fallback_uid != 0) {
            ordered.add (fallback_uid);
        }
        int count = (int) ordered.length;
        if (count <= 0) {
            return {};
        }
        uint64[] result = new uint64[count];
        for (int i = 0; i < count; i++) {
            uint64 u = ordered[(uint) i];
            result[i] = u;
        }
        return result;
    }

    private static uint64[] copy_uid_array (uint64[] src) {
        uint64[] dst = new uint64[src.length];
        for (int i = 0; i < src.length; i++) {
            dst[i] = src[i];
        }
        return dst;
    }

    private uint count_remaining_windows_after_batch (uint64[] moved_uids) {
        uint remaining = 0;
        uint n = workspace.windows.get_n_items ();
        for (uint i = 0; i < n; i++) {
            var w = (Dock.Window) workspace.windows.get_item (i);
            bool is_moved = false;
            foreach (uint64 u in moved_uids) {
                if (u == w.uid) {
                    is_moved = true;
                    break;
                }
            }
            if (!is_moved) {
                remaining++;
            }
        }
        return remaining;
    }

    private Gdk.Paintable? lookup_window_icon_paintable (Dock.Window win, int size) {
        var display = Gdk.Display.get_default ();
        if (display != null) {
            var theme = Gtk.IconTheme.get_for_display (display);
            var paintable = theme.lookup_by_gicon (
                win.icon,
                size,
                int.max (1, get_scale_factor ()),
                get_direction (),
                (Gtk.IconLookupFlags) 0
            );
            if (paintable != null) {
                return paintable;
            }
        }
        return null;
    }

    private Gdk.Paintable build_batch_drag_paintable (Dock.Window grabbed_win, Gtk.Image fallback_img) {
        var preview_icons = new GenericArray<Gdk.Paintable> ();

        // Put grabbed window's icon on top (index 0)
        var primary_paintable = lookup_window_icon_paintable (grabbed_win, 48);
        if (primary_paintable == null) {
            primary_paintable = new Gtk.WidgetPaintable (fallback_img).get_current_image ();
        }
        if (primary_paintable != null) {
            preview_icons.add (primary_paintable);
        }

        // Add up to 2 additional selected windows behind it
        unowned var ws_sys = WindowSystem.get_default ();
        foreach (uint64 uid in active_drag_uids) {
            if (preview_icons.length >= 3) {
                break;
            }
            if (uid == grabbed_win.uid) {
                continue;
            }
            var w = ws_sys.find_window (uid);
            if (w == null) {
                continue;
            }
            var p = lookup_window_icon_paintable (w, 48);
            if (p != null) {
                preview_icons.add (p);
            }
        }

        return new BatchDragPaintable (preview_icons, active_drag_uids.length);
    }

    private void rebuild () {
        bool had_focus = (focus_ctrl != null && focus_ctrl.contains_focus);
        rebuilding = true;

        tile_labels.length = 0;
        tile_uids.length = 0;
        tile_wraps.length = 0;
        tile_boxes.length = 0;

        prune_selection_to_workspace ();
        reset_double_click_tracking ();

        Gtk.Widget? child_widget;
        while ((child_widget = flow_box.get_first_child ()) != null) {
            flow_box.remove (child_widget);
        }

        uint n = workspace.windows.get_n_items ();
        if (n == 0) {
            scrolled.visible = false;
            empty_icon.visible = true;
            rebuilding = false;
            return;
        }

        empty_icon.visible = false;
        scrolled.visible = true;

        uint cols = uint.min (4, n);
        flow_box.min_children_per_line = uint.min (2, cols);
        flow_box.max_children_per_line = cols;

        var app_counts = new HashTable<string, int> (str_hash, str_equal);
        for (uint i = 0; i < n; i++) {
            var win = (Dock.Window) workspace.windows.get_item (i);
            if (win.app_id != "") {
                app_counts[win.app_id] = app_counts[win.app_id] + 1;
            }
        }

        for (uint i = 0; i < n; i++) {
            var win = (Dock.Window) workspace.windows.get_item (i);
            bool prefer_title = (win.app_id != "") && (app_counts[win.app_id] > 1);
            flow_box.append (create_window_tile (win, prefer_title));
        }

        rebuilding = false;
        if (had_focus && visible && !morph_bin.is_closing ()) {
            grab_focus ();
        }
    }

    private Gtk.FlowBoxChild create_window_tile (Dock.Window win, bool prefer_title) {
        bool zh = is_zh_locale ();

        string clean_title = win.title.strip ();
        string clean_app = win.app_name.strip ();
        string caption = "";
        if (prefer_title && clean_title != "") {
            caption = clean_title;
        } else if (clean_app != "") {
            caption = clean_app;
        } else if (clean_title != "") {
            caption = clean_title;
        } else {
            caption = zh ? "窗口" : "Window";
        }

        string tip = clean_title;
        if (tip == "") {
            tip = clean_app;
        } else if (clean_app != "" && tip != clean_app && !tip.contains (clean_app)) {
            tip = "%s — %s".printf (clean_app, tip);
        }

        var tile_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
            halign = Gtk.Align.FILL,
            valign = Gtk.Align.START,
            tooltip_text = tip
        };
        tile_box.add_css_class ("workspace-window-tile");
        if (win.has_focus) {
            tile_box.add_css_class ("focused");
        }
        if (win.is_hidden) {
            tile_box.add_css_class ("hidden-window");
        }

        var icon_img = new Gtk.Image () {
            pixel_size = 48,
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER
        };
        var icon_display = Gdk.Display.get_default ();
        if (icon_display != null) {
            var theme = Gtk.IconTheme.get_for_display (icon_display);
            var crisp_paintable = theme.lookup_by_gicon (
                win.icon,
                48,
                int.max (2, get_scale_factor () * 2),
                get_direction (),
                (Gtk.IconLookupFlags) 0
            );
            if (crisp_paintable != null) {
                icon_img.set_from_paintable (crisp_paintable);
            } else {
                icon_img.gicon = win.icon;
            }
        } else {
            icon_img.gicon = win.icon;
        }
        icon_img.add_css_class ("workspace-window-icon");

        var label = new Gtk.Label (caption) {
            halign = Gtk.Align.CENTER,
            justify = Gtk.Justification.CENTER,
            wrap = true,
            wrap_mode = Pango.WrapMode.WORD_CHAR,
            lines = 2,
            ellipsize = Pango.EllipsizeMode.END,
            max_width_chars = 11
        };
        label.add_css_class ("workspace-window-label");
        label.opacity = ((morph_bin.get_progress () - 0.45) / 0.55).clamp (0.0, 1.0);
        tile_labels.add (label);

        tile_box.append (icon_img);
        tile_box.append (label);

        var check_badge = new SelectionCheckBadge ();
        var tile_wrap = new Gtk.Overlay () {
            child = tile_box
        };
        tile_wrap.add_css_class ("workspace-window-tile-wrap");
        tile_wrap.add_overlay (check_badge);

        if (is_uid_selected (win.uid)) {
            tile_wrap.add_css_class ("selected");
            tile_box.add_css_class ("selected");
        }

        tile_uids.add (win.uid);
        tile_wraps.add (tile_wrap);
        tile_boxes.add (tile_box);

        Gdk.ModifierType tile_press_mods = 0;
        bool pending_double_click = false;

        var click = new Gtk.GestureClick () {
            button = 0
        };
        click.pressed.connect ((n_press, x, y) => {
            // Never claim BUTTON_PRIMARY on press so ImmediateDragSource can initiate drags cleanly
            uint btn = click.get_current_button ();
            if (btn == Gdk.BUTTON_MIDDLE) {
                click.set_state (Gtk.EventSequenceState.CLAIMED);
            } else if (btn == Gdk.BUTTON_PRIMARY) {
                tile_press_mods = query_current_modifiers (click);
                bool mod_held = (tile_press_mods & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK)) != 0;
                bool is_repeat_plain = (last_plain_click_uid == win.uid) && (n_press >= 2 || is_within_double_click_window (win.uid));
                pending_double_click = !mod_held && is_repeat_plain;
            }
        });
        click.released.connect ((n_press, x, y) => {
            if (dragging_out || morph_bin.is_closing () || !tile_box.contains (x, y)) {
                tile_press_mods = 0;
                pending_double_click = false;
                return;
            }
            switch (click.get_current_button ()) {
                case Gdk.BUTTON_PRIMARY:
                    click.set_state (Gtk.EventSequenceState.CLAIMED);
                    var mods = tile_press_mods | query_current_modifiers (click);
                    bool should_activate = pending_double_click;
                    tile_press_mods = 0;
                    pending_double_click = false;
                    bool shift = (mods & Gdk.ModifierType.SHIFT_MASK) != 0;
                    bool ctrl = (mods & Gdk.ModifierType.CONTROL_MASK) != 0;
                    if (shift) {
                        reset_double_click_tracking ();
                        select_range_to (win.uid, ctrl);
                    } else if (ctrl) {
                        reset_double_click_tracking ();
                        toggle_uid_selection (win.uid);
                    } else if (should_activate) {
                        activate_window_tile (win.uid);
                    } else {
                        select_single_uid (win.uid);
                        record_plain_click (win.uid);
                    }
                    break;
                case Gdk.BUTTON_MIDDLE:
                    tile_press_mods = 0;
                    pending_double_click = false;
                    reset_double_click_tracking ();
                    click.set_state (Gtk.EventSequenceState.CLAIMED);
                    WindowSystem.get_default ().close_window.begin (win.uid);
                    break;
                default:
                    tile_press_mods = 0;
                    pending_double_click = false;
                    break;
            }
        });
        click.cancel.connect (() => {
            tile_press_mods = 0;
            pending_double_click = false;
        });
        click.stopped.connect (() => {
            tile_press_mods = 0;
            pending_double_click = false;
        });
        tile_box.add_controller (click);

        var tile_drag = new ImmediateDragSource () {
            actions = Gdk.DragAction.MOVE
        };
        tile_drag.set_start_validator ((ox, oy, start_mods) => {
            var mods = tile_press_mods | start_mods | query_current_modifiers (tile_drag.gesture);
            if (pending_double_click || (mods & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK)) != 0) {
                // Slightly wider dead-zone during double-click or Ctrl/Shift multi-select so tiny pointer jitter never misfires drags
                return (ox * ox + oy * oy) >= (14.0 * 14.0);
            }
            return true;
        });
        tile_drag.prepare.connect ((x, y) => {
            var mods = tile_press_mods | tile_drag.start_modifiers | query_current_modifiers (tile_drag.gesture);
            tile_press_mods = 0;
            pending_double_click = false;
            reset_double_click_tracking ();
            bool mod_held = (mods & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK)) != 0;

            uint64[] drag_uids;
            if (is_uid_selected (win.uid)) {
                drag_uids = collect_ordered_selected_uids (win.uid);
            } else if (mod_held) {
                add_uid_to_selection (win.uid);
                selection_anchor_uid = win.uid;
                update_selection_visuals ();
                drag_uids = collect_ordered_selected_uids (win.uid);
            } else {
                clear_selection ();
                drag_uids = { win.uid };
            }

            active_drag_uids = drag_uids;
            var batch = new WindowDragBatch (workspace, copy_uid_array (drag_uids));
            active_drag_batch = batch;

            var batch_val = Value (typeof (WindowDragBatch));
            batch_val.set_object (batch);
            var batch_provider = new Gdk.ContentProvider.for_value (batch_val);

            if (drag_uids.length == 1) {
                var win_val = Value (typeof (Dock.Window));
                win_val.set_object (win);
                var win_provider = new Gdk.ContentProvider.for_value (win_val);
                Gdk.ContentProvider[] providers = { batch_provider, win_provider };
                return new Gdk.ContentProvider.union ((owned) providers);
            }

            return batch_provider;
        });
        tile_drag.drag_begin.connect ((source, drag) => {
            if (active_drag_uids.length > 1) {
                var batch_paintable = build_batch_drag_paintable (win, icon_img);
                source.set_icon (batch_paintable, BatchDragPaintable.HOTSPOT_X, BatchDragPaintable.HOTSPOT_Y);
            } else {
                var paintable = lookup_window_icon_paintable (win, 48);
                if (paintable == null) {
                    paintable = new Gtk.WidgetPaintable (icon_img).get_current_image ();
                }
                source.set_icon (paintable, 24, 24);
            }

            dragging_out = true;
            drag_left_popover = false;
            pointer_over_popover = true;
            set_batch_dragging_visuals (true);
            add_css_class ("dragging-out");
            if (!is_transparency_reduced ()) {
                WindowSystem.get_default ().set_dock_popover_blur_opacity.begin (0.52);
            }
        });
        tile_drag.drag_cancel.connect ((drag, reason) => {
            bool left = drag_left_popover || !pointer_over_popover;
            uint64[] dragged = copy_uid_array (active_drag_uids);

            if (reason == Gdk.DragCancelReason.NO_TARGET && left) {
                clear_selection ();
                finish_drag_ui (true);
                if (dragged.length > 1) {
                    pull_windows_to_active_workspace.begin (dragged, win.uid);
                } else {
                    pull_window_to_active_workspace.begin (win);
                }
            } else {
                finish_drag_ui (false);
            }
            // Return false so GTK4 always runs its complete drag-cancel cleanup
            return false;
        });
        tile_drag.drag_end.connect ((drag, delete_data) => {
            var batch = active_drag_batch;
            if (batch != null && batch.drop_accepted) {
                if (batch.was_noop) {
                    finish_drag_ui (false);
                } else {
                    uint remaining = count_remaining_windows_after_batch (batch.uids);
                    clear_selection ();
                    if (remaining == 0) {
                        finish_drag_ui (true);
                    } else {
                        arm_close_if_emptied_window ();
                        finish_drag_ui (false);
                    }
                }
            } else {
                finish_drag_ui (false);
            }
        });
        tile_drag.attach_to (tile_box);
        tile_box.set_data<ImmediateDragSource> ("tile-drag-source", tile_drag);

        return new Gtk.FlowBoxChild () {
            child = tile_wrap,
            can_focus = true,
            focusable = true
        };
    }

    private void finish_drag_ui (bool should_close) {
        if (!dragging_out) {
            return;
        }
        dragging_out = false;
        set_batch_dragging_visuals (false);
        active_drag_uids = {};
        active_drag_batch = null;
        remove_css_class ("dragging-out");
        if (!is_transparency_reduced () && active_popover == this) {
            WindowSystem.get_default ().set_dock_popover_blur_opacity.begin (1.0);
        }

        bool need_rebuild = pending_rebuild;
        pending_rebuild = false;

        if (should_close) {
            Idle.add_once (() => {
                if (visible) {
                    close_grid_animated ();
                }
            });
        } else if (visible) {
            Idle.add_once (() => {
                if (!visible || dragging_out || morph_bin.is_closing ()) {
                    return;
                }
                if (need_rebuild) {
                    if (close_if_emptied_after_move && workspace.windows.get_n_items () == 0) {
                        cancel_close_if_emptied_timer ();
                        clear_selection ();
                        close_grid_animated ();
                        return;
                    }
                    rebuild ();
                }
                var main_win = get_root () as MainWindow;
                if (main_win != null && main_win.is_active && focus_ctrl != null && !focus_ctrl.contains_focus) {
                    grab_focus ();
                }
            });
        }
    }

    private void compute_emerge_origin (out int origin_x, out int origin_y) {
        origin_x = 0;
        origin_y = 0;

        var display = Gdk.Display.get_default ();
        var root_widget = get_root () as Gtk.Widget;
        var root_window = get_root () as Gtk.Window;
        if (display == null) {
            return;
        }

        Gdk.Monitor? monitor = null;
        if (root_window != null) {
            var surface = root_window.get_surface ();
            if (surface != null) {
                monitor = display.get_monitor_at_surface (surface);
            }
        }
        if (monitor == null) {
            var monitors = display.get_monitors ();
            if (monitors.get_n_items () > 0) {
                monitor = (Gdk.Monitor) monitors.get_item (0);
            }
        }
        if (monitor == null) {
            return;
        }

        var geom = monitor.get_geometry ();
        int icon_sz = dock_settings != null ? dock_settings.get_int ("icon-size") : Launcher.ICON_SIZE;
        int dock_bar_h = icon_sz + Launcher.PADDING * 2 + BottomMargin.get_size ();
        int card_gap = 12;

        origin_x = geom.x + geom.width / 2;
        origin_y = geom.y + int.max (0, geom.height - dock_bar_h - card_gap);

        if (root_window != null) {
            int dock_w = root_window.get_width ();
            int dock_h = root_window.get_height ();
            int dock_left = geom.x + (geom.width - dock_w) / 2;
            int dock_top = geom.y + geom.height - dock_h;

            var anchor = get_parent ();
            if (anchor != null && root_widget != null) {
                Graphene.Rect bounds;
                if (anchor.compute_bounds (root_widget, out bounds)) {
                    origin_x = (int) Math.round (dock_left + bounds.get_x () + bounds.get_width () * 0.5);
                    int anchor_top = (int) Math.round (dock_top + bounds.get_y ());
                    int card_half_h = 0;
                    if (card_bg != null && card_bg.get_height () > 1) {
                        card_half_h = card_bg.get_height () / 2;
                    }
                    origin_y = int.max (geom.y, anchor_top - card_gap - card_half_h);
                }
            }
        }
    }

    private async void pull_window_to_active_workspace (Dock.Window win) {
        int origin_x, origin_y;
        compute_emerge_origin (out origin_x, out origin_y);
        unowned var ws_sys = WindowSystem.get_default ();
        int active_ws = ws_sys.active_workspace;
        if (win.workspace_index != active_ws) {
            yield ws_sys.move_window_to_workspace (win.uid, active_ws);
        }
        yield ws_sys.emerge_window_from_point (win.uid, origin_x, origin_y);
    }

    private async void pull_windows_to_active_workspace (uint64[] uids, uint64 primary_uid) {
        if (uids.length == 0) {
            return;
        }
        int origin_x, origin_y;
        compute_emerge_origin (out origin_x, out origin_y);
        unowned var ws_sys = WindowSystem.get_default ();
        int active_ws = ws_sys.active_workspace;

        yield WorkspaceSystem.get_default ().move_windows_to_workspace (uids, active_ws);

        uint64 emerge_uid = (primary_uid != 0) ? primary_uid : uids[uids.length - 1];
        yield ws_sys.emerge_window_from_point (emerge_uid, origin_x, origin_y);
    }
}
