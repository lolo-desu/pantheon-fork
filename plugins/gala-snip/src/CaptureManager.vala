/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Instant per-monitor GPU freeze (Clutter.Stage.paint_to_content) with lazy
 * CPU pixel readback for cursor magnifier loupe and lossless multi-monitor PNG crop.
 */

namespace GalaSnip {

    public class MonitorCapture : GLib.Object {
        public int index;
        public Mtk.Rectangle geom;
        public float scale;
        public Clutter.Content content;
        public int tex_width;
        public int tex_height;

        private uint8[]? cached_bgra = null;
        private int cached_stride = 0;
        private bool readback_failed = false;

        public double scale_x {
            get {
                return geom.width > 0 ? (double) tex_width / (double) geom.width : (double) scale;
            }
        }

        public double scale_y {
            get {
                return geom.height > 0 ? (double) tex_height / (double) geom.height : (double) scale;
            }
        }

        public MonitorCapture (int index, Mtk.Rectangle geom, float scale, Clutter.Content content, int tw, int th) {
            this.index = index;
            this.geom = geom;
            this.scale = scale;
            this.content = content;
            this.tex_width = tw;
            this.tex_height = th;
        }

        public bool contains_stage_point (double sx, double sy) {
            return sx >= (double) geom.x && sx < (double) (geom.x + geom.width) &&
                   sy >= (double) geom.y && sy < (double) (geom.y + geom.height);
        }

        public bool contains_stage_point_inclusive (double sx, double sy) {
            return sx >= (double) geom.x && sx <= (double) (geom.x + geom.width) &&
                   sy >= (double) geom.y && sy <= (double) (geom.y + geom.height);
        }

        public double distance_sq_to_stage_point (double sx, double sy) {
            double cx = sx.clamp ((double) geom.x, (double) (geom.x + geom.width));
            double cy = sy.clamp ((double) geom.y, (double) (geom.y + geom.height));
            double dx = sx - cx;
            double dy = sy - cy;
            return dx * dx + dy * dy;
        }

        /**
         * Lazily read back GPU Cogl.Texture into CPU BGRA_8888_PRE (Cairo ARGB32/RGB24 native) buffer.
         * Never called during initial Start() freeze so desktop freeze stays <10ms.
         */
        public bool ensure_pixels () {
            if (cached_bgra != null) {
                return true;
            }
            if (readback_failed || tex_width <= 0 || tex_height <= 0) {
                return false;
            }

            var tex_content = content as Clutter.TextureContent;
            if (tex_content == null) {
                readback_failed = true;
                warning ("gala-snip: monitor %d content is not a Clutter.TextureContent", index);
                return false;
            }

            unowned Cogl.Texture? tex = tex_content.get_texture ();
            if (tex == null || !tex.is_get_data_supported ()) {
                readback_failed = true;
                warning ("gala-snip: monitor %d texture does not support cogl_texture_get_data", index);
                return false;
            }

            int stride = Cairo.Format.RGB24.stride_for_width (tex_width);
            if (stride <= 0) {
                readback_failed = true;
                return false;
            }

            size_t total = (size_t) stride * (size_t) tex_height;
            uint8[] buf = new uint8[total];

            int written = tex.get_data (Cogl.PixelFormat.BGRA_8888_PRE, (uint) stride, buf);
            if (written <= 0) {
                readback_failed = true;
                warning ("gala-snip: cogl_texture_get_data failed for monitor %d", index);
                return false;
            }

            cached_bgra = (owned) buf;
            cached_stride = stride;
            return true;
        }

        public unowned uint8[]? get_bgra_pixels (out int stride) {
            if (!ensure_pixels () || cached_bgra == null) {
                stride = 0;
                return null;
            }
            stride = cached_stride;
            return cached_bgra;
        }

        public bool sample_physical_pixel (int px, int py, out uint8 r, out uint8 g, out uint8 b) {
            r = 0;
            g = 0;
            b = 0;
            if (!ensure_pixels () || cached_bgra == null) {
                return false;
            }
            int cx = px.clamp (0, tex_width - 1);
            int cy = py.clamp (0, tex_height - 1);
            size_t off = (size_t) cy * (size_t) cached_stride + (size_t) cx * 4;
            if (off + 3 >= cached_bgra.length) {
                return false;
            }
            // Little-endian BGRA_8888_PRE: [0]=B, [1]=G, [2]=R, [3]=A
            b = cached_bgra[off];
            g = cached_bgra[off + 1];
            r = cached_bgra[off + 2];
            return true;
        }

        public void release_buffers () {
            cached_bgra = null;
            cached_stride = 0;
        }
    }

    public class CaptureManager : GLib.Object {
        public GenericArray<MonitorCapture> monitors { get; private set; }
        public int stage_x { get; private set; default = 0; }
        public int stage_y { get; private set; default = 0; }
        public int stage_w { get; private set; default = 0; }
        public int stage_h { get; private set; default = 0; }

        public CaptureManager () {
            monitors = new GenericArray<MonitorCapture> ();
        }

        /**
         * Instantly freeze all monitors into GPU Cogl.Textures via Clutter.Stage.paint_to_content().
         * Per-monitor capture preserves native fractional scale (e.g. 1.25x) and upright stage
         * orientation even on rotated monitors (e.g. upside-down HDMI-2), with zero disk I/O.
         */
        public bool freeze_all (Gala.WindowManager wm) {
            release ();

            unowned Meta.Display display = wm.get_display ();
            unowned Clutter.Stage stage = wm.stage;
            int n_mon = display.get_n_monitors ();
            if (n_mon <= 0) {
                warning ("gala-snip: display reports 0 monitors");
                return false;
            }

            int min_x = int.MAX;
            int min_y = int.MAX;
            int max_x = int.MIN;
            int max_y = int.MIN;

            for (int i = 0; i < n_mon; i++) {
                Mtk.Rectangle geom = display.get_monitor_geometry (i);
                if (geom.width <= 0 || geom.height <= 0) {
                    continue;
                }

                float scale = display.get_monitor_scale (i);
                if (scale <= 0.0f) {
                    scale = 1.0f;
                }

                Clutter.Content? content = null;
                try {
#if HAS_MUTTER14
                    content = stage.paint_to_content (
                        geom,
                        scale,
                        Clutter.PaintFlag.NO_CURSORS | Clutter.PaintFlag.CLEAR
                    );
#else
                    content = stage.paint_to_content (
                        geom,
                        scale,
                        null,
                        Clutter.PaintFlag.NO_CURSORS | Clutter.PaintFlag.CLEAR
                    );
#endif
                } catch (GLib.Error e) {
                    warning ("gala-snip: paint_to_content failed for monitor %d: %s", i, e.message);
                    continue;
                }

                if (content == null) {
                    warning ("gala-snip: paint_to_content returned null for monitor %d", i);
                    continue;
                }

                int tw = (int) Math.ceil ((double) geom.width * (double) scale);
                int th = (int) Math.ceil ((double) geom.height * (double) scale);
                var tex_content = content as Clutter.TextureContent;
                if (tex_content != null) {
                    unowned Cogl.Texture? tex = tex_content.get_texture ();
                    if (tex != null) {
                        uint w = tex.get_width ();
                        uint h = tex.get_height ();
                        if (w > 0 && h > 0) {
                            tw = (int) w;
                            th = (int) h;
                        }
                    }
                }

                var cap = new MonitorCapture (i, geom, scale, content, tw, th);
                monitors.add (cap);

                if (geom.x < min_x) min_x = geom.x;
                if (geom.y < min_y) min_y = geom.y;
                if (geom.x + geom.width > max_x) max_x = geom.x + geom.width;
                if (geom.y + geom.height > max_y) max_y = geom.y + geom.height;
            }

            if (monitors.length == 0) {
                return false;
            }

            stage_x = min_x;
            stage_y = min_y;
            stage_w = max_x - min_x;
            stage_h = max_y - min_y;
            return true;
        }

        public unowned MonitorCapture? find_monitor_at (double sx, double sy) {
            for (int i = 0; i < monitors.length; i++) {
                unowned MonitorCapture m = monitors[i];
                if (m.contains_stage_point (sx, sy)) {
                    return m;
                }
            }
            // Boundary / outside fallback: pick the monitor with minimum distance to (sx, sy)
            // so outer right/bottom edges (e.g. HDMI-2 x=4096 or y=1280) stay on that monitor
            // instead of jumping back to monitors[0].
            unowned MonitorCapture? nearest = null;
            double best_dist_sq = double.MAX;
            for (int i = 0; i < monitors.length; i++) {
                unowned MonitorCapture m = monitors[i];
                if (m.contains_stage_point_inclusive (sx, sy)) {
                    return m;
                }
                double d2 = m.distance_sq_to_stage_point (sx, sy);
                if (d2 < best_dist_sq) {
                    best_dist_sq = d2;
                    nearest = m;
                }
            }
            if (nearest != null) {
                return nearest;
            }
            if (monitors.length > 0) {
                return monitors[0];
            }
            return null;
        }

        public bool sample_stage_pixel (double sx, double sy, out uint8 r, out uint8 g, out uint8 b, out int phys_x, out int phys_y) {
            r = 0;
            g = 0;
            b = 0;
            phys_x = 0;
            phys_y = 0;

            unowned MonitorCapture? m = find_monitor_at (sx, sy);
            if (m == null) {
                return false;
            }

            int px = (int) Math.floor ((sx - (double) m.geom.x) * m.scale_x);
            int py = (int) Math.floor ((sy - (double) m.geom.y) * m.scale_y);
            px = px.clamp (0, m.tex_width - 1);
            py = py.clamp (0, m.tex_height - 1);
            phys_x = px;
            phys_y = py;

            return m.sample_physical_pixel (px, py, out r, out g, out b);
        }

        /**
         * Sample a (2*radius+1) x (2*radius+1) RGB patch centered on the physical pixel under (sx, sy).
         * Returns tightly packed RGB triplets (length = side * side * 3).
         */
        public bool sample_loupe_patch (double sx, double sy, int radius, out uint8[] rgb_patch, out uint8 center_r, out uint8 center_g, out uint8 center_b) {
            int side = radius * 2 + 1;
            rgb_patch = new uint8[side * side * 3];
            center_r = 0;
            center_g = 0;
            center_b = 0;

            unowned MonitorCapture? m = find_monitor_at (sx, sy);
            if (m == null || !m.ensure_pixels ()) {
                return false;
            }

            int cx = (int) Math.floor ((sx - (double) m.geom.x) * m.scale_x);
            int cy = (int) Math.floor ((sy - (double) m.geom.y) * m.scale_y);
            cx = cx.clamp (0, m.tex_width - 1);
            cy = cy.clamp (0, m.tex_height - 1);

            int stride = 0;
            unowned uint8[]? pixels = m.get_bgra_pixels (out stride);
            if (pixels == null || stride <= 0) {
                return false;
            }

            int idx = 0;
            for (int dy = -radius; dy <= radius; dy++) {
                int py = cy + dy;
                bool y_ok = (py >= 0 && py < m.tex_height);
                for (int dx = -radius; dx <= radius; dx++) {
                    int px = cx + dx;
                    if (y_ok && px >= 0 && px < m.tex_width) {
                        size_t off = (size_t) py * (size_t) stride + (size_t) px * 4;
                        if (off + 3 < pixels.length) {
                            uint8 b = pixels[off];
                            uint8 g = pixels[off + 1];
                            uint8 r = pixels[off + 2];
                            rgb_patch[idx] = r;
                            rgb_patch[idx + 1] = g;
                            rgb_patch[idx + 2] = b;
                            if (dx == 0 && dy == 0) {
                                center_r = r;
                                center_g = g;
                                center_b = b;
                            }
                        }
                    }
                    idx += 3;
                }
            }
            return true;
        }

        /**
         * Compute exact output physical pixel dimensions for a stage logical selection rectangle.
         */
        public void compute_physical_size (double x1, double y1, double x2, double y2, out int phys_w, out int phys_h) {
            double rx1 = Math.fmin (x1, x2);
            double ry1 = Math.fmin (y1, y2);
            double rx2 = Math.fmax (x1, x2);
            double ry2 = Math.fmax (y1, y2);

            unowned MonitorCapture? single = find_single_containing_monitor (rx1, ry1, rx2, ry2);
            if (single != null) {
                int px1 = ((int) Math.round ((rx1 - (double) single.geom.x) * single.scale_x)).clamp (0, single.tex_width - 1);
                int py1 = ((int) Math.round ((ry1 - (double) single.geom.y) * single.scale_y)).clamp (0, single.tex_height - 1);
                int px2 = ((int) Math.round ((rx2 - (double) single.geom.x) * single.scale_x)).clamp (px1 + 1, single.tex_width);
                int py2 = ((int) Math.round ((ry2 - (double) single.geom.y) * single.scale_y)).clamp (py1 + 1, single.tex_height);
                phys_w = px2 - px1;
                phys_h = py2 - py1;
                return;
            }

            double max_scale = 1.0;
            for (int i = 0; i < monitors.length; i++) {
                unowned MonitorCapture m = monitors[i];
                if (rects_intersect (rx1, ry1, rx2, ry2, m.geom)) {
                    double ms = Math.fmax (m.scale_x, m.scale_y);
                    if (ms > max_scale) {
                        max_scale = ms;
                    }
                }
            }
            phys_w = int.max (1, (int) Math.round ((rx2 - rx1) * max_scale));
            phys_h = int.max (1, (int) Math.round ((ry2 - ry1) * max_scale));
        }

        private unowned MonitorCapture? find_single_containing_monitor (double rx1, double ry1, double rx2, double ry2) {
            const double EPS = 0.51;
            for (int i = 0; i < monitors.length; i++) {
                unowned MonitorCapture m = monitors[i];
                if (rx1 >= (double) m.geom.x - EPS &&
                    ry1 >= (double) m.geom.y - EPS &&
                    rx2 <= (double) (m.geom.x + m.geom.width) + EPS &&
                    ry2 <= (double) (m.geom.y + m.geom.height) + EPS) {
                    return m;
                }
            }
            return null;
        }

        private static bool rects_intersect (double rx1, double ry1, double rx2, double ry2, Mtk.Rectangle mg) {
            return rx2 > (double) mg.x && rx1 < (double) (mg.x + mg.width) &&
                   ry2 > (double) mg.y && ry1 < (double) (mg.y + mg.height);
        }

        /**
         * Losslessly crop the selected stage rectangle from the frozen monitor captures and encode as PNG.
         * Fast path copies 1:1 native physical pixels directly on single-monitor selections;
         * multi-monitor path stitches intersecting monitors seamlessly at max monitor scale.
         */
        public uint8[]? export_crop_png (double x1, double y1, double x2, double y2, out int out_phys_w, out int out_phys_h) {
            out_phys_w = 0;
            out_phys_h = 0;

            double rx1 = Math.fmin (x1, x2).clamp ((double) stage_x, (double) (stage_x + stage_w));
            double ry1 = Math.fmin (y1, y2).clamp ((double) stage_y, (double) (stage_y + stage_h));
            double rx2 = Math.fmax (x1, x2).clamp ((double) stage_x, (double) (stage_x + stage_w));
            double ry2 = Math.fmax (y1, y2).clamp ((double) stage_y, (double) (stage_y + stage_h));

            if (rx2 - rx1 < 1.0 || ry2 - ry1 < 1.0) {
                return null;
            }

            Cairo.ImageSurface? surface = null;

            unowned MonitorCapture? single = find_single_containing_monitor (rx1, ry1, rx2, ry2);
            if (single != null) {
                int src_stride = 0;
                unowned uint8[]? src_pixels = single.get_bgra_pixels (out src_stride);
                if (src_pixels == null || src_stride <= 0) {
                    return null;
                }

                int px1 = ((int) Math.round ((rx1 - (double) single.geom.x) * single.scale_x)).clamp (0, single.tex_width - 1);
                int py1 = ((int) Math.round ((ry1 - (double) single.geom.y) * single.scale_y)).clamp (0, single.tex_height - 1);
                int px2 = ((int) Math.round ((rx2 - (double) single.geom.x) * single.scale_x)).clamp (px1 + 1, single.tex_width);
                int py2 = ((int) Math.round ((ry2 - (double) single.geom.y) * single.scale_y)).clamp (py1 + 1, single.tex_height);

                int crop_w = px2 - px1;
                int crop_h = py2 - py1;
                out_phys_w = crop_w;
                out_phys_h = crop_h;

                surface = new Cairo.ImageSurface (Cairo.Format.RGB24, crop_w, crop_h);
                if (surface.status () != Cairo.Status.SUCCESS) {
                    return null;
                }

                surface.flush ();
                unowned uchar[] dst_data = surface.get_data ();
                int dst_stride = surface.get_stride ();
                size_t row_bytes = (size_t) crop_w * 4;

                for (int row = 0; row < crop_h; row++) {
                    size_t src_off = (size_t) (py1 + row) * (size_t) src_stride + (size_t) px1 * 4;
                    size_t dst_off = (size_t) row * (size_t) dst_stride;
                    if (src_off + row_bytes <= src_pixels.length && dst_off + row_bytes <= (size_t) dst_stride * (size_t) crop_h) {
                        Memory.copy ((uint8*) dst_data + dst_off, (uint8*) src_pixels + src_off, row_bytes);
                    }
                }
                surface.mark_dirty ();
            } else {
                // Multi-monitor spanning stitch
                double out_scale = 1.0;
                for (int i = 0; i < monitors.length; i++) {
                    unowned MonitorCapture m = monitors[i];
                    if (rects_intersect (rx1, ry1, rx2, ry2, m.geom)) {
                        double ms = Math.fmax (m.scale_x, m.scale_y);
                        if (ms > out_scale) {
                            out_scale = ms;
                        }
                    }
                }

                int out_w = int.max (1, (int) Math.round ((rx2 - rx1) * out_scale));
                int out_h = int.max (1, (int) Math.round ((ry2 - ry1) * out_scale));
                out_phys_w = out_w;
                out_phys_h = out_h;

                surface = new Cairo.ImageSurface (Cairo.Format.RGB24, out_w, out_h);
                if (surface.status () != Cairo.Status.SUCCESS) {
                    return null;
                }

                var cr = new Cairo.Context (surface);
                cr.set_source_rgb (0.0, 0.0, 0.0);
                cr.paint ();

                for (int i = 0; i < monitors.length; i++) {
                    unowned MonitorCapture m = monitors[i];
                    if (!rects_intersect (rx1, ry1, rx2, ry2, m.geom)) {
                        continue;
                    }
                    int src_stride = 0;
                    unowned uint8[]? src_pixels = m.get_bgra_pixels (out src_stride);
                    if (src_pixels == null || src_stride <= 0) {
                        continue;
                    }

                    var src_surf = new Cairo.ImageSurface.for_data (
                        (uchar[]) src_pixels,
                        Cairo.Format.RGB24,
                        m.tex_width,
                        m.tex_height,
                        src_stride
                    );
                    if (src_surf.status () != Cairo.Status.SUCCESS) {
                        continue;
                    }

                    double dst_x = ((double) m.geom.x - rx1) * out_scale;
                    double dst_y = ((double) m.geom.y - ry1) * out_scale;
                    double sx_ratio = out_scale / m.scale_x;
                    double sy_ratio = out_scale / m.scale_y;

                    cr.save ();
                    cr.translate (dst_x, dst_y);
                    cr.scale (sx_ratio, sy_ratio);
                    cr.set_source_surface (src_surf, 0.0, 0.0);
                    unowned Cairo.Pattern pat = cr.get_source ();
                    bool exact = Math.fabs (sx_ratio - 1.0) < 0.002 && Math.fabs (sy_ratio - 1.0) < 0.002;
                    pat.set_filter (exact ? Cairo.Filter.NEAREST : Cairo.Filter.BEST);
                    cr.paint ();
                    cr.restore ();
                }
            }

            var byte_arr = new ByteArray ();
            var status = surface.write_to_png_stream ((chunk) => {
                byte_arr.append ((uint8[]) chunk);
                return Cairo.Status.SUCCESS;
            });

            if (status != Cairo.Status.SUCCESS || byte_arr.len == 0) {
                warning ("gala-snip: Cairo PNG encode failed (status=%d)", (int) status);
                return null;
            }

            uint8[] result = new uint8[byte_arr.len];
            Memory.copy (result, byte_arr.data, byte_arr.len);
            return result;
        }

        public void release () {
            for (int i = 0; i < monitors.length; i++) {
                monitors[i].release_buffers ();
            }
            monitors.remove_range (0, monitors.length);
            stage_x = 0;
            stage_y = 0;
            stage_w = 0;
            stage_h = 0;
        }
    }
}
