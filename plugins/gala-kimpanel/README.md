# gala-kimpanel

Pure-Wayland native **Gala 8.6.2 (Mutter 51)** compositor plugin implementing Fcitx5's `kimpanel` (`org.kde.impanel` / `org.kde.impanel2`) protocol with elementary OS 8 Pantheon Blueberry concentric `R11 / 6px / R5` styling.

专为 **elementary OS Pantheon 8 Wayland (Gala 8.6.2 / Mutter 51)** 打造的原生合成器内嵌 Fcitx5 输入法候选框插件（`libkimpanel.so`），彻底告别 XWayland 模糊缩放与漂移光标，原生支持 `1.25×` / `2×` 分数倍 HiDPI 锐利渲染与像素级光标跟随。

![gala-kimpanel light and dark preview](assets/gala-kimpanel-preview.png)

---

## Features / 核心特性

- **Pure-Wayland Compositor Rendering (`Clutter.Actor` + `Gala.Drawing.Canvas` + `PangoCairo`)**:
  - Attached directly to `wm.ui_group` above all windows and panels without ever stealing keyboard focus.
  - Queries exact monitor fractional scale (`display.get_monitor_scale` / `get_resource_scale`, e.g. `1.25×` on 1440p HiDPI) with physical-pixel quantum alignment — **zero XWayland bilinear blur**.
- **Pixel-Exact Caret Positioning & Multi-Monitor Smart Clamping**:
  - Full `SetRelativeSpotRectV2(i,i,i,i,d)`, `SetRelativeSpotRect(i,i,i,i)`, `SetSpotRect(i,i,i,i)`, and `UpdateSpotLocation(i,i)` support using `Meta.Window.protocol_to_stage_rect` + `Meta.WindowActor` origin.
  - Automatically clamps to active monitor bounds and flips cleanly **above** the input caret when typing near the bottom of the screen.
- **Faithful elementary OS 8 Pantheon Blueberry Concentric Design (`R11 / 6px / R5`)**:
  - Live Light/Dark auto-switching watching `io.elementary.settings-daemon.prefers-color-scheme` (`color-scheme`), `org.gnome.desktop.interface` (`color-scheme`), and `Gala.Drawing.StyleManager`.
  - Exact `elementary-pantheon` / `elementary-pantheon-dark` card gradients, `1px` crisp borders, specular inner bevels, analytical dual-layer Gaussian ambient + contact drop shadows, Blueberry highlight pills (`rx=5` concentric inside `rx=11` with `6px` uniform padding), baseline-aligned `90%` candidate labels, and `1.55px` rounded `<` / `>` chevrons.
  - Click candidates or `<` / `>` arrows, hover highlight, and mouse-wheel paging without losing focus.
- **Seamless Tray Icon Continuity (`TrayBridge`)**:
  - Because Fcitx5 suspends `classicui` (including its `notificationitem` tray) whenever `kimpanel` is active, `gala-kimpanel` bridges Fcitx5's `RegisterProperties` / `UpdateProperty` signals to `org.kde.StatusNotifierItem` (`/StatusNotifierItem`) + `com.canonical.dbusmenu` (`/MenuBar`) so `wingpanel-tray` keeps the crisp symbolic Fcitx5/Rime tray indicator and menu seamlessly.

---

## Build & Install / 构建与安装

### Dependencies (Arch Linux / CachyOS)

```bash
sudo pacman -S --needed gala mutter vala meson ninja cairo pango libgee fcitx5
```

### Build & Install to `/usr/local/lib/gala/plugins/`

> `/usr/local/lib/gala/plugins/libkimpanel.so` is pacman-safe and loaded automatically by Gala (when built with `/usr/local/lib/gala/plugins` plugin search path, or install with `--prefix=/usr` for stock Gala).

```bash
meson setup build --prefix=/usr/local --buildtype=release
meson compile -C build

# Verify 0 undefined symbols and RUNPATH=/usr/lib/mutter-51
ldd -r build/libkimpanel.so | grep -iE "undefined|not found" || echo "ABI OK"

sudo meson install -C build
```

> **Note:** Do **not** restart Gala inside a live Wayland session (it terminates the session). Log out and back in, or reboot, to activate `libkimpanel.so`. Fcitx5's built-in `kimpanel` addon (`UIPriority=50`, `OnDemand=True`) activates automatically as soon as `org.kde.impanel` appears on the session D-Bus.

### Standalone Visual Preview Renderer

`gala-kimpanel-preview` compiles the exact same `src/Theme.vala` + `src/Renderer.vala` into a standalone executable for pixel-level HiDPI inspection:

```bash
./build/gala-kimpanel-preview preview.png 2.0
```
