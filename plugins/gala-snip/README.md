# gala-snip

Compositor-native, Snipaste-grade **GPU freeze screenshot overlay** implemented as a native **Gala 8.6.2 (Mutter 51)** plugin (`/usr/local/lib/gala/plugins/libpantheon-snip.so`) plus an ultra-fast (~2ms) C D-Bus trigger (`/usr/local/bin/pantheon-snip-trigger`).

## Why Compositor-Native?

External Wayland screenshot apps must wait for portal capture + PNG encode/decode + window creation, and because they are ordinary client windows, another window can cover them or steal focus mid-capture.

`gala-snip` runs directly inside Gala's compositor scenegraph:
- **Instant `<10ms` GPU Freeze**: Captures every monitor directly into GPU `Cogl.Texture`s via `Clutter.Stage.paint_to_content()` at each monitor's exact fractional scale (e.g. `1.25×` → `2560×1440` on `DP-1`, `2560×1600` on `HDMI-2`) in upright stage orientation — zero disk I/O, zero startup PNG encoding, and rotation-safe on inverted monitors.
- **Uncoverable System Modal Grab**: Mounts at the absolute top of `wm.ui_group` (above all windows, Wingpanel, Dock, and notifications) and acquires `wm.push_modal(this, true)` with `Gala.ModalActions.NONE` + `wm.stage.set_key_focus(this)`.
- **Silky 200Hz Interaction**: Uses 4 GPU scrim quads and 4 GPU border strips (zero full-screen redraws) paired with small physical-pixel-aligned `Gala.Drawing.Canvas` widgets (`NEAREST` filtering, 4px alignment quantum at `1.25×`).

## Features & Shortcuts

- **Smart Window Auto-Detect (Pre-drag)**: Snapshots visible Z-ordered windows on the active workspace (`Meta.Display.sort_windows_by_stacking`) so hovering highlights the topmost window; single-click snaps selection to that window, or drag to draw any custom region.
- **8 Tactile Resize Handles + Drag-to-Reposition**: Grab any corner/edge to resize or drag inside the selection to move.
- **Floating Physical Dimension Badge**: Live `W × H` physical pixel dimensions anchored above top-left.
- **11×11 Cursor Magnifier Loupe**: Live zoomed pixel grid + crosshair + `#RRGGBB` readout; press **`C`** to copy the hex color to clipboard and exit.
- **Elementary OS 8 Floating Action Toolbar** (adapts live to Light/Dark mode):
  - **Copy** (`Enter` / `Ctrl+C` / Double-Click inside selection): Lossless crop → native Mutter `Meta.SelectionSourceMemory` clipboard (with `wl-copy` fallback) → subtle 160ms 4-edge Slate/Blueberry vignette pulse (no full-screen white flash!).
  - **Pin to Screen** (`F3` / `T`): Exports PNG to `/tmp/pantheon-snip-pin-XXXXXX.png` and launches `pantheon-pin`.
  - **Annotate / Edit** (`E`): Exports PNG to `/tmp/pantheon-snip-edit-XXXXXX.png` and launches `satty -f <file>`.
  - **Save** (`Ctrl+S` / `S`): Saves `Screenshot_YYYYMMDD_HHMMSS.png` to `<XDG_PICTURES_DIR>/Screenshots` (or `<XDG_PICTURES_DIR>/截图` when XDG Pictures ends with `图片`; overridable via `screenshot_dir` in `~/.config/pantheon-plus/settings.conf`) + copies to clipboard + notification + edge vignette pulse.
  - **Cancel** (`Esc` / Right-Click): Right-click once to clear an active selection; right-click again (or press `Esc` anytime) to cancel immediately.
  - **Select All** (`Ctrl+A`): Selects the current monitor (press again for the entire multi-monitor desktop).
  - **Fine Nudge** (`Arrow keys` / `Shift+Arrow`): Nudges selection by `1px` / `10px`.

## D-Bus Interface

- **Bus Name**: `org.pantheon.gala.Snip` (Session Bus)
- **Object Path**: `/org/pantheon/gala/Snip`
- **Methods**:
  - `Start() -> (b)` — Freeze desktop and open modal snip overlay
  - `Cancel()` — Close active overlay cleanly
  - `IsActive() -> (b)` — Query whether snip overlay is currently active

## Trigger Binary & Seamless Fallback

`/usr/local/bin/pantheon-snip-trigger` calls `org.pantheon.gala.Snip.Start()` over `libgio` in ~2ms. If `org.pantheon.gala.Snip` is not registered yet (e.g. before logging out/in after first install), it seamlessly `exec()`s `~/.local/bin/pantheon-snip`.

## Build & Install

```bash
meson setup build --prefix=/usr/local --libdir=lib --buildtype=release
ninja -C build
sudo ninja -C build install
```

Installs:
- `/usr/local/lib/gala/plugins/libpantheon-snip.so`
- `/usr/local/bin/pantheon-snip-trigger`

Takes effect on next login / Gala session start.

## License

GPL-3.0-or-later
