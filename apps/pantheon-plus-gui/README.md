# Pantheon Plus Control Center (`pantheon-plus`)

Native **elementary OS 8 / Granite 7 / GTK4** control-center GUI for viewing live status and configuring all **Pantheon Plus** desktop enhancements.

## Features

- **概览与状态**: Live status of Gala plugins (`/proc/<gala>/maps`), Wingpanel indicators (`/proc/<wingpanel>/maps`), Dock, `pantheon-clip.service`, `pantheon-snip`/`pantheon-pin`, the no-flash `xdg-desktop-portal-pantheon`, and `pantheon-caffeine` (with quick toggle). Includes safe quick actions to reload Wingpanel, restart Dock, or open the config directory (never kills or restarts Gala).
- **窗口与圆角**: Live 150ms hot-reloading controls for `~/.config/gala-rounded-corners.conf` (`enabled`, `radius`, `round_in_overview`, `keep_csd_shadows`, `border_alpha`, `debug`) with automatic non-destructive `--window-radius` / `border-radius` sync to `~/.config/gtk-3.0/gtk.css` and `~/.config/gtk-4.0/gtk.css`, plus `workspaces-only-on-primary` and single-tap `Super_L` overview toggles.
- **顶栏与 Dock**: Safe read/write management of `~/.config/pantheon-plus/settings.conf` (`dock_tray_wake`, `dock_tray_dot`, `dock_hover_zoom`, `dock_workspace_right_click_delete`, `tray_left_click_activate`, `wingpanel_popover_animation`), 12h/24h Chinese natural time-of-day clock format (syncing GSettings & AccountsService), and non-destructive managed GTK4 CSS toggles for hiding the Applications magnifying glass and 100% idle top-bar transparency.
- **输入法与效率**: Live `gala-kimpanel` status, Fcitx5 `Win+~` quickphrase toggle (`~/.config/fcitx5/conf/quickphrase.conf`), `pantheon-clip.service` live toggle with history count, and `pantheon-snip` / no-flash portal status.
- **外观与电源**: Toggle `elementary-pantheon-milo` ↔ `elementary` icon themes, toggle global `IBM Plex Sans SC` + `Maple Mono NF CN` fontconfig/GSettings enhancement (with automatic backup/restore), persistent **Caffeine (防熄屏与休眠)** backed by `pantheon-caffeine` (`org.gnome.SessionManager` + `org.freedesktop.ScreenSaver` + `org.freedesktop.login1`) with live countdown & timed auto-off notifications, and configure `idle-delay` screen blanking.

## Caffeine CLI (`pantheon-caffeine`)

```bash
pantheon-caffeine on --minutes 60 --mode idle-sleep
pantheon-caffeine status --json
pantheon-caffeine off
```

## Usage

```bash
pantheon-plus
pantheon-plus --page windows
pantheon-plus --color-scheme dark
```
