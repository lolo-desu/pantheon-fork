# gala-pop-shell

Native Gala 8.6+ (Mutter 51) plugin (`libpop-shell.so`) exposing the `com.System76.PopShell` session D-Bus interface at `/com/System76/PopShell` so `pop-launcher`'s `pop_shell` plugin can list, focus, and close active Pantheon windows natively in MRU order across all workspaces.

## D-Bus Interface

- **Bus name:** `com.System76.PopShell`
- **Object path:** `/com/System76/PopShell`
- **Interface:** `com.System76.PopShell`
- **Methods:**
  - `WindowList () -> a((uu)sss)` — Returns MRU normal windows as `((generation, id), title, description, desktop_entry)`. Non-active workspaces are annotated in `description` (`App · 工作区 N`) when multiple workspaces exist.
  - `WindowFocus ((uu) entity)` — Unminimizes if needed, switches to the window's workspace (or activates directly when sticky), and focuses the window (clearing any active highlight).
  - `WindowQuit ((uu) entity)` — Requests graceful close (`Meta.Window.delete`) and clears any active highlight.
  - `WindowHighlight ((uu) entity)` — Draws the Alt+Tab-matched pure-line hollow wireframe preview around the target window (only when visible on the active workspace; clears highlight otherwise).
  - `ClearHighlight ()` — Immediately clears the active wireframe window highlight.

## Build & Install

```bash
meson setup /tmp/gala-pop-shell-build --prefix=/usr/local --buildtype=release
ninja -C /tmp/gala-pop-shell-build
sudo ninja -C /tmp/gala-pop-shell-build install
rm -rf /tmp/gala-pop-shell-build
```

Installs `/usr/local/lib/gala/plugins/libpop-shell.so`. Takes effect on next Gala session start.
