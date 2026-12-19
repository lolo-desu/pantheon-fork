/*
 * Copyright (C) 2026 Milo / Pantheon Tools
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Shared fractional-HiDPI alignment and Cairo rounded-rectangle helpers for
 * Pantheon Plus Gala plugins (gala-kimpanel, gala-snip).
 *
 * Declared as namespace-level internal functions (no GObject / GType) so
 * multiple Gala plugins compiled standalone can include this file without
 * any GType or dynamic symbol collision inside the gala process.
 */

namespace PantheonPlus.HiDpiUtils {

    /**
     * Compute smallest integer step q <= 8 so q * scale is an exact integer
     * (e.g. 1.25 -> 4, 1.5 -> 2, 1.75 -> 4, 2.0 -> 1) for 1:1 physical pixels.
     */
    internal int alignment_quantum (float scale) {
        for (int q = 1; q <= 8; q++) {
            float prod = scale * (float) q;
            if (Math.fabsf (prod - Math.roundf (prod)) < 0.002f) {
                return q;
            }
        }
        return 1;
    }

    internal int align_up (int val, int quantum) {
        if (quantum <= 1) {
            return val;
        }
        int rem = val % quantum;
        return rem == 0 ? val : val + (quantum - rem);
    }

    internal int snap_nearest (int val, int quantum) {
        if (quantum <= 1) {
            return val;
        }
        return (int) Math.round ((double) val / (double) quantum) * quantum;
    }

    internal void rounded_rect (Cairo.Context cr, double x, double y, double w, double h, double r) {
        double rad = Math.fmin (r, Math.fmin (w * 0.5, h * 0.5));
        if (rad < 0.0) {
            rad = 0.0;
        }
        cr.new_sub_path ();
        cr.arc (x + w - rad, y + rad, rad, -Math.PI * 0.5, 0.0);
        cr.arc (x + w - rad, y + h - rad, rad, 0.0, Math.PI * 0.5);
        cr.arc (x + rad, y + h - rad, rad, Math.PI * 0.5, Math.PI);
        cr.arc (x + rad, y + rad, rad, Math.PI, Math.PI * 1.5);
        cr.close_path ();
    }
}
