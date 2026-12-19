# gala-rounded-corners

Native **Gala 8.6.2 (Mutter 51)** GPU fragment shader plugin (`/usr/local/lib/gala/plugins/librounded-corners.so`) that enforces **uniform, anti-aliased 4-corner rounding** across all normal, dialog, and utility windows — eliminating asymmetric **"上圆下方"** (rounded top, sharp 90° square bottom) and mismatched corner radii across GTK3, GTK4, Electron, Chromium, Firefox, Qt, Steam, QQ, WeChat, Discord, and XWayland apps.

![gala-rounded-corners GPU verification preview](assets/gala-rounded-corners-preview.png)

## Why This Exists

On elementary OS 8 (`io.elementary.stylesheet.*`):
- Native GTK4 CSD windows use `border-radius: 0.5rem` (`~6–6.5px`) on all 4 corners.
- Native GTK3 windows (`window:not(.popup):not(.menu) > decoration`) and server-side decorated XWayland windows (`window.ssd` via `mutter-x11-frames`) use `border-radius: 6px 6px 0 0` — literally **rounded top, square bottom ("上圆下方")**.
- Third-party Electron, Qt, Firefox, Steam, QQ, and WeChat windows each draw completely different radii (`0px`, `6px`, `8px`, `10px`, `12px`, or square bottoms).

`gala-rounded-corners` attaches a custom **1:1 physical-pixel Mutter 51 `Clutter.Effect`** (`Cogl.Offscreen` + `Clutter.LayerNode.to_framebuffer` + shared `Cogl.SnippetHook.FRAGMENT` pipeline) directly to window actors in the compositor:
- **Zero-blur 1:1 physical-pixel FBO at fractional scales (`1.25×` / `1.5×` / `1.75×`)**: Bypasses Mutter 51's `ClutterOffscreenEffect` bug (which allocates FBOs at `ceilf(resource_scale) = 2.0×` and composites with `GL_LINEAR`, double-resampling native `1.25×` apps like Firefox). Instead, our effect allocates its `Cogl.Offscreen` FBO at the exact `Clutter.StageView` scale (`view.get_scale()`), snapped to exact integer physical pixels (`floorf((stage - view) * scale)`), with translation-invariant texture dimensions and `COGL_PIPELINE_FILTER_NEAREST` when unscaled/unrotated (automatically switching to `LINEAR` during scale/rotate animations). Interior pixels (`99.5%` of the window) are **bit-for-bit identical (`0/255` diff)** to direct rendering.
- **100% app coverage (Wayland subsurfaces & XWayland borderless)**: Computes corner geometry directly from live `Meta.Window.get_frame_rect()` rather than assuming `buffer_rect >= 16px`, covering Chromium/Electron Ozone Wayland apps (Antigravity, Discord, VSCode) that use 1×1 root buffers + GPU subsurfaces, borderless `depth=32` XWayland clients (Steam), GTK3/GTK4/libadwaita, Firefox, Qt, WeChat, and QQ. Tracks `window_created`, `window.shown`, `notify::allocation`, `notify::window-type`, `first-frame`, `effects-completed`, `window_group`/`top_window_group`, and `display.restacked`.
- **Radial live shadow remapping (zero bright triangular notch)**: Attaches directly to `Meta.WindowActor` for both Wayland CSD and XWayland (`MetaShadow`) windows. In all 4 corner quadrants, the shader performs a smooth manual bilinear shadow fetch from the two adjacent straight edges at exact radial distance `d` via `cogl_sampler0` with `C¹`-continuous `dir.y²` angular blending and composites the anti-aliased rounded corner over it with premultiplied Porter-Duff OVER — filling both CSD corner wedges and XWayland `MetaShadow` `opaque_region` cutouts seamlessly while keeping `NEAREST` filtering on the window interior.
- **4× RGSS anti-aliased curvature + zero tangent step**: Evaluates exact rounded-rectangle SDF coverage with a 4× Rotated-Grid Supersampling (`±0.375, ±0.125`) kernel that adapts smoothly from razor-sharp axis-aligned straight edges (`0.00px`/`1.00px`) to isotropic `~1.3px` anti-aliasing along 45° corner arcs, with physical-pixel snapped `u_bounds` so there is zero stair-stepping and zero tangent jog.
- **Continuous Pantheon perimeter border & straight-edge spike elimination**: Strips stray `1px` outer dark borders (such as GTK3 CSD `box-shadow: 0 0 0 1px rgba(0,0,0,0.75)` on Firefox and Steam's `1px` outer black border) uniformly across both straight edges and corners (`rc_pad` 2.0→0.0px, alpha rejection `> 0.55`), and renders a single continuous, 4× RGSS anti-aliased elementary OS 8 perimeter hairline (`0.45` dark / `0.18` light) + subtle dark-mode inner highlight (`0.06`) unbroken around all 4 straight edges and all 4 `10px` corners.
- **Uniform `10.0px` corner curvature across all toolkits & Steam windows**: Paired with `gtk-3.0/gtk.css` and `gtk-4.0/gtk.css` (`--window-radius: 10px`) plus automatic `1.0`-physical-px outer-rim inset for Steam's borderless `depth=32` XWayland windows (`steam` / `steamwebhelper`), every windowed app — including all Steam main and secondary windows — shares the exact same smooth `10.0px` corner curvature.
- **Rounded maximized & half-tiled windows in Multitasking View / Window Overview**: Detects `GalaMultitaskingView`, `GalaWindowOverview`, and `wm.window_group` visibility across the full open/idle/close animation. Maximized, half-tiled, fullscreen, and minimized windows immediately receive smooth `10.0px` 4× RGSS rounded corners + Pantheon hairline border (matching floating windows and Gala's `WindowClone` `ShadowEffect`) and switch to `COGL_PIPELINE_FILTER_LINEAR` inside `Clutter.Clone` (`is_in_clone_paint()` / `force_linear`) for crisp downscaled previews.
- **200Hz Gaming / Direct Scanout safe**: The instant Overview closes back to the normal desktop, the effect is completely **removed** (`remove_effect`) from fullscreen, maximized, half-tiled, and minimized windows (freeing FBO VRAM and preserving square flush edges + 200Hz Mutter 51 Direct Scanout / unredirect with zero overhead).
- **Live hot-reload config + optional debug logger**: Edit `~/.config/gala-rounded-corners.conf` without restarting Gala (`GLib.FileMonitor`), including `debug=true` to log per-window tracking decisions to `journalctl --user`.

## Build & Install

```bash
meson setup build --prefix=/usr/local --libdir=lib --buildtype=release
ninja -C build
sudo ninja -C build install
```

Installs `/usr/local/lib/gala/plugins/librounded-corners.so` with `RUNPATH: [/usr/local/lib/gala:/usr/lib/mutter-51]`. Takes effect on next login / Gala session start.

## Configuration (Optional, Hot-Reloaded)

Works out of the box with zero configuration (`radius=10.0` logical px). To customize, create `~/.config/gala-rounded-corners.conf`:

```ini
# Enable or disable globally (default: true)
enabled=true

# Uniform corner radius in logical pixels (default: 10.0, range: 0–48)
radius=10

# Preserve client-side drop shadows outside frame_rect (default: true)
keep_csd_shadows=true

# Round maximized/half-tiled/fullscreen windows while in Multitasking View / Window Overview (default: true)
round_in_overview=true

# Continuous perimeter hairline opacity (default: auto = 0.45 dark / 0.18 light; 0.0 disables)
border_alpha=auto

# Optional per-window attach/skip debug logging to journalctl --user (default: false)
debug=false

# Extra comma-separated WM_CLASS / gtk_application_id exclusions
exclude=com.example.App,another-wm-class
```

Built-in exclusions: `gala`, `wingpanel`, `plank`, `io.elementary.dock`, `io.pantheon.snip`, `io.pantheon.snip.pin`, `pantheon-snip`, `io.elementary.pantheon.launcher`, `pantheon-launcher`.

## License

GPL-3.0-or-later
