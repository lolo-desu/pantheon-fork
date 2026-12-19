#!/usr/bin/env bash
# Sync current user's Pantheon theme, Wingpanel CSS, icons, monitors.xml, and wallpaper
# into LightDM + lightdm-pantheon-greeter (pure Wayland).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TARGET_USER="${SUDO_USER:-$USER}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
TARGET_UID="$(id -u "$TARGET_USER")"
LIGHTDM_HOME="$(getent passwd lightdm | cut -d: -f6)"
LIGHTDM_HOME="${LIGHTDM_HOME:-/var/lib/lightdm}"

sudo install -d -m 755 /etc/lightdm/lightdm.conf.d
sudo install -Dm644 "$SCRIPT_DIR/50-pantheon-wayland.conf" \
    /etc/lightdm/lightdm.conf.d/50-pantheon-wayland.conf

# Ensure allow-guest=false is explicitly present directly under [Seat:*] in /etc/lightdm/lightdm.conf
# (Switchboard User Accounts reads /etc/lightdm/lightdm.conf directly to detect guest session status)
if [[ -f /etc/lightdm/lightdm.conf ]]; then
    sudo python3 - <<'PYEOF'
from pathlib import Path
p = Path("/etc/lightdm/lightdm.conf")
lines = p.read_text(encoding="utf-8").splitlines()
out = []
in_seat = False
has_allow_guest = False
for line in lines:
    stripped = line.strip()
    if stripped.startswith("[") and stripped.endswith("]"):
        if in_seat and not has_allow_guest:
            out.append("allow-guest=false")
            has_allow_guest = True
        in_seat = (stripped == "[Seat:*]")
        out.append(line)
        continue
    if in_seat and stripped.startswith("allow-guest="):
        if not has_allow_guest:
            out.append("allow-guest=false")
            has_allow_guest = True
        continue
    out.append(line)
if in_seat and not has_allow_guest:
    out.append("allow-guest=false")
p.write_text("\n".join(out) + "\n", encoding="utf-8")
PYEOF
fi

sudo install -d -m 755 -o lightdm -g lightdm \
    "$LIGHTDM_HOME/.config" \
    "$LIGHTDM_HOME/.config/gtk-3.0" \
    "$LIGHTDM_HOME/.config/gtk-4.0" \
    "$LIGHTDM_HOME/.config/dconf" \
    "$LIGHTDM_HOME/.config/environment.d" \
    "$LIGHTDM_HOME/.local" \
    "$LIGHTDM_HOME/.local/share" \
    "$LIGHTDM_HOME/.local/share/icons"

# Ensure lightdm's systemd --user & xdg-desktop-portal resolve Pantheon portals cleanly
printf 'XDG_CURRENT_DESKTOP=Pantheon\nDISABLE_LSFGVK=1\n' | \
    sudo tee "$LIGHTDM_HOME/.config/environment.d/10-pantheon-greeter.conf" >/dev/null
sudo chown lightdm:lightdm "$LIGHTDM_HOME/.config/environment.d/10-pantheon-greeter.conf"
sudo chmod 0644 "$LIGHTDM_HOME/.config/environment.d/10-pantheon-greeter.conf"

if [[ -f "$TARGET_HOME/.config/monitors.xml" ]]; then
    sudo install -Dm644 -o lightdm -g lightdm "$TARGET_HOME/.config/monitors.xml" "$LIGHTDM_HOME/.config/monitors.xml"
    sudo install -Dm644 "$TARGET_HOME/.config/monitors.xml" /etc/xdg/monitors.xml
fi

for gtk_ver in gtk-3.0 gtk-4.0; do
    if [[ -f "$TARGET_HOME/.config/$gtk_ver/settings.ini" ]]; then
        sudo install -Dm644 -o lightdm -g lightdm \
            "$TARGET_HOME/.config/$gtk_ver/settings.ini" \
            "$LIGHTDM_HOME/.config/$gtk_ver/settings.ini"
    elif [[ -f "$REPO_ROOT/theme/$gtk_ver/settings.ini" ]]; then
        sudo install -Dm644 -o lightdm -g lightdm \
            "$REPO_ROOT/theme/$gtk_ver/settings.ini" \
            "$LIGHTDM_HOME/.config/$gtk_ver/settings.ini"
    fi
done

if [[ -f "$TARGET_HOME/.config/gtk-4.0/gtk.css" ]]; then
    sudo install -Dm644 -o lightdm -g lightdm "$TARGET_HOME/.config/gtk-4.0/gtk.css" "$LIGHTDM_HOME/.config/gtk-4.0/gtk.css"
elif [[ -f "$REPO_ROOT/theme/gtk-4.0/gtk.css" ]]; then
    sudo install -Dm644 -o lightdm -g lightdm "$REPO_ROOT/theme/gtk-4.0/gtk.css" "$LIGHTDM_HOME/.config/gtk-4.0/gtk.css"
fi

# Read live user GSettings (with safe defaults)
read_gs() {
    gsettings get "$1" "$2" 2>/dev/null | tr -d "'" || echo "$3"
}

USER_ICON_THEME="$(read_gs org.gnome.desktop.interface icon-theme elementary-pantheon-milo)"
USER_COLOR_SCHEME="$(read_gs org.gnome.desktop.interface color-scheme prefer-dark)"
USER_FONT_NAME="$(read_gs org.gnome.desktop.interface font-name 'IBM Plex Sans 10')"
USER_DOC_FONT_NAME="$(read_gs org.gnome.desktop.interface document-font-name 'IBM Plex Sans 10')"
USER_MONO_FONT_NAME="$(read_gs org.gnome.desktop.interface monospace-font-name 'Maple Mono NF CN 10')"
USER_TEXT_SCALE="$(read_gs org.gnome.desktop.interface text-scaling-factor 0.97)"
USER_GTK_THEME="$(read_gs org.gnome.desktop.interface gtk-theme io.elementary.stylesheet.blueberry)"
USER_CURSOR_THEME="$(read_gs org.gnome.desktop.interface cursor-theme elementary)"
USER_CURSOR_SIZE="$(read_gs org.gnome.desktop.interface cursor-size 24)"
USER_CLOCK_FORMAT="$(read_gs org.gnome.desktop.interface clock-format 12h)"

# Mirror custom icon theme into LightDM's home so greeter renders identical icons
if [[ -d "$TARGET_HOME/.local/share/icons/elementary-pantheon-milo" ]]; then
    sudo rm -rf "$LIGHTDM_HOME/.local/share/icons/elementary-pantheon-milo"
    sudo cp -a "$TARGET_HOME/.local/share/icons/elementary-pantheon-milo" \
        "$LIGHTDM_HOME/.local/share/icons/elementary-pantheon-milo"
    sudo chown -R lightdm:lightdm "$LIGHTDM_HOME/.local/share/icons/elementary-pantheon-milo"
elif [[ -d "$REPO_ROOT/theme/icons/elementary-pantheon-milo" ]]; then
    sudo rm -rf "$LIGHTDM_HOME/.local/share/icons/elementary-pantheon-milo"
    sudo cp -a "$REPO_ROOT/theme/icons/elementary-pantheon-milo" \
        "$LIGHTDM_HOME/.local/share/icons/elementary-pantheon-milo"
    sudo chown -R lightdm:lightdm "$LIGHTDM_HOME/.local/share/icons/elementary-pantheon-milo"
fi

if [[ -f "$TARGET_HOME/.local/share/icons/default/index.theme" ]]; then
    sudo install -Dm644 -o lightdm -g lightdm \
        "$TARGET_HOME/.local/share/icons/default/index.theme" \
        "$LIGHTDM_HOME/.local/share/icons/default/index.theme"
fi

# Mirror current user's wallpaper to a world-readable location (URL-decoding file:// URI cleanly)
WALLPAPER_URI="$(gsettings get org.gnome.desktop.background picture-uri 2>/dev/null | tr -d "'")"
WALLPAPER_PATH="$(python3 -c 'import sys, urllib.parse; u=sys.argv[1]; print(urllib.parse.unquote(u[7:]) if u.startswith("file://") else urllib.parse.unquote(u))' "$WALLPAPER_URI")"
GREETER_WALLPAPER=""
if [[ -n "$WALLPAPER_PATH" && -f "$WALLPAPER_PATH" ]]; then
    EXT="${WALLPAPER_PATH##*.}"
    GREETER_WALLPAPER="/usr/share/backgrounds/${TARGET_USER}-wallpaper.${EXT}"
    sudo install -Dm644 "$WALLPAPER_PATH" "$GREETER_WALLPAPER"
    sudo busctl set-property org.freedesktop.Accounts \
        "/org/freedesktop/Accounts/User${TARGET_UID}" \
        org.freedesktop.DisplayManager.AccountsService BackgroundFile s \
        "$GREETER_WALLPAPER" 2>/dev/null || true
fi

# Prevent lock screen / AccountsService from unexpectedly suspending on AC at 20 min
sudo busctl set-property org.freedesktop.Accounts \
    "/org/freedesktop/Accounts/User${TARGET_UID}" \
    io.elementary.pantheon.AccountsService SleepInactiveACType i 0 2>/dev/null || true
sudo busctl set-property org.freedesktop.Accounts \
    "/org/freedesktop/Accounts/User${TARGET_UID}" \
    io.elementary.pantheon.AccountsService SleepInactiveACTimeout i 0 2>/dev/null || true

sudo -u lightdm env HOME="$LIGHTDM_HOME" XDG_CONFIG_HOME="$LIGHTDM_HOME/.config" \
    XDG_DATA_HOME="$LIGHTDM_HOME/.local/share" \
    TARGET_USER="$TARGET_USER" GREETER_WALLPAPER="$GREETER_WALLPAPER" \
    USER_ICON_THEME="$USER_ICON_THEME" USER_COLOR_SCHEME="$USER_COLOR_SCHEME" \
    USER_FONT_NAME="$USER_FONT_NAME" USER_DOC_FONT_NAME="$USER_DOC_FONT_NAME" \
    USER_MONO_FONT_NAME="$USER_MONO_FONT_NAME" USER_TEXT_SCALE="$USER_TEXT_SCALE" \
    USER_GTK_THEME="$USER_GTK_THEME" USER_CURSOR_THEME="$USER_CURSOR_THEME" \
    USER_CURSOR_SIZE="$USER_CURSOR_SIZE" USER_CLOCK_FORMAT="$USER_CLOCK_FORMAT" \
    dbus-run-session -- bash -euo pipefail -c '
    gsettings set org.gnome.desktop.a11y.applications screen-magnifier-enabled false
    gsettings set org.gnome.desktop.interface scaling-factor 0
    gsettings set org.gnome.desktop.interface text-scaling-factor "$USER_TEXT_SCALE"
    gsettings set org.gnome.desktop.interface font-name "$USER_FONT_NAME"
    gsettings set org.gnome.desktop.interface document-font-name "$USER_DOC_FONT_NAME"
    gsettings set org.gnome.desktop.interface monospace-font-name "$USER_MONO_FONT_NAME"
    gsettings set org.gnome.desktop.interface font-hinting "slight"
    gsettings set org.gnome.desktop.interface gtk-theme "$USER_GTK_THEME"
    gsettings set org.gnome.desktop.interface icon-theme "$USER_ICON_THEME"
    gsettings set org.gnome.desktop.interface cursor-theme "$USER_CURSOR_THEME"
    gsettings set org.gnome.desktop.interface cursor-size "$USER_CURSOR_SIZE"
    gsettings set org.gnome.desktop.interface color-scheme "$USER_COLOR_SCHEME"
    gsettings set org.gnome.desktop.interface clock-format "$USER_CLOCK_FORMAT"
    gsettings set org.gnome.desktop.peripherals.keyboard numlock-state true
    gsettings set org.gnome.desktop.peripherals.keyboard remember-numlock-state true
    gsettings set io.elementary.settings-daemon.prefers-color-scheme color-scheme "$USER_COLOR_SCHEME"
    gsettings set io.elementary.desktop.wingpanel use-transparency true
    gsettings set io.elementary.greeter last-user "$TARGET_USER"
    gsettings set io.elementary.greeter last-session-type "pantheon-wayland"
    if [[ -n "$GREETER_WALLPAPER" ]]; then
        gsettings set org.gnome.desktop.background picture-uri "file://${GREETER_WALLPAPER}"
        gsettings set org.gnome.desktop.background picture-uri-dark "file://${GREETER_WALLPAPER}"
        gsettings set org.gnome.desktop.background picture-options "zoom"
    fi
'

echo "Pantheon Greeter (LightDM Wayland) configuration synced for user: $TARGET_USER"
