# wingpanel-tray

Native **GTK4 / `libwingpanel-9`** System Tray (**StatusNotifierItem / Ayatana AppIndicator**) indicator plugin for **elementary OS Pantheon 8 (`wingpanel 8.0.4+`)**.

为 **Pantheon 8 Wingpanel (`wingpanel-9` / GTK4)** 原生打造的右上角后台应用系统托盘插件（`libtray.so`），完整支持 **Steam、QQ、微信、Discord、Fcitx5、Sunshine** 等所有基于 StatusNotifierItem / AppIndicator 的应用。

---

## Features / 功能特性

- **Built-in `org.kde.StatusNotifierWatcher` D-Bus Server**:
  - Owns `org.kde.StatusNotifierWatcher` (`/StatusNotifierWatcher`) on the session bus and registers `org.kde.StatusNotifierHost-<pid>` so apps immediately detect a live tray host (`IsStatusNotifierHostRegistered = true`).
  - Handles all real-world registration formats (`:1.xxx`, `org.kde.StatusNotifierItem-pid-id`, `/org/ayatana/NotificationItem/...`, and `bus/path`).
  - Falls back cleanly to remote host-client mode if another `StatusNotifierWatcher` is already active.
  - Tracks `org.freedesktop.DBus.NameOwnerChanged` for instant cleanup when apps exit.
- **Full Icon Rendering Pipeline (Crisp HiDPI `16px`)**:
  - Absolute icon paths (Electron / WeChat / QQ temp files).
  - Custom `IconThemePath` lookup (direct files, isolated `Gtk.IconTheme`, and unstructured `apps`/`status` subdirs).
  - System GTK4 `Gtk.IconTheme`.
  - **`IconPixmap` (`a(iiay)` ARGB32 network-byte-order pixel buffers)** converted to `Gdk.MemoryTexture` (used by Qt / Electron apps like Sunshine, Steam, QQ, WeChat, Discord).
  - Live updates via `NewIcon`, `NewAttentionIcon`, `NewTitle`, `NewStatus`, `NewToolTip`, `NewIconThemePath`, and `XAyatanaNewLabel`.
- **Native Pantheon 8 Interaction & `com.canonical.dbusmenu` Popover**:
  - **Left-click**: Calls `Activate(x, y)` (or opens the native Wingpanel popover when `ItemIsMenu == true` or `Activate` is unsupported).
  - **Right-click**: Opens the app's `com.canonical.dbusmenu` directly inside **Wingpanel's own `IndicatorPopover`** (proper Gala / Wayland focus & click-outside dismissal) using native `modelbutton` styling, checkmark/radio toggles, item icons, separators, and slide-left/right nested submenus (with lazy `AboutToShow` refresh). Falls back to `ContextMenu(x, y)` if no DBusMenu is exposed.
  - **Middle-click & Scroll**: Dispatches `SecondaryActivate(x, y)` and `Scroll(delta, orientation)`.
  - **Indicator Slot Pooling**: Recycles hidden `ayatana-tray-*` indicator slots across app restarts/exits to avoid upstream Wingpanel 8.0.4 `IndicatorBar.remove_indicator` list-mutation aborts and keep memory usage bounded.
  - **Greeter-safe**: Returns `null` on `ServerType.GREETER` so user tray apps never appear on the lock/login screen.

---

## Dependencies / 构建依赖

### Arch Linux / CachyOS

```bash
sudo pacman -S --needed \
  vala meson ninja gcc pkgconf \
  wingpanel gtk4 granite7 libgee gdk-pixbuf2
```

---

## Build & Install / 编译与安装

```bash
cd wingpanel-tray
meson setup build --prefix=/usr
ninja -C build
sudo ninja -C build install
```

This installs `libtray.so` into `/usr/lib/wingpanel-9/libtray.so` (queried automatically from `pkg-config --variable=indicatorsdir wingpanel-9`).

Restart Wingpanel (Gala respawns it automatically):

```bash
pkill -f '(^|/)io\.elementary\.wingpanel($| )'
```

---

## Verification / 验证

```bash
# 1. Verify Wingpanel loaded the tray indicator(s)
gdbus call --session \
  --dest org.elementary.wingpanel \
  --object-path /org/elementary/wingpanel \
  --method org.gtk.Actions.DescribeAll

# 2. Verify StatusNotifierWatcher and live registered apps
gdbus call --session \
  --dest org.kde.StatusNotifierWatcher \
  --object-path /StatusNotifierWatcher \
  --method org.freedesktop.DBus.Properties.GetAll org.kde.StatusNotifierWatcher
```

---

## Uninstall / 卸载

```bash
sudo rm -f /usr/lib/wingpanel-9/libtray.so
pkill -f '(^|/)io\.elementary\.wingpanel($| )'
```

## License

[MIT](../LICENSE)
