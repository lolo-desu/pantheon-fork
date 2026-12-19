#!/usr/bin/env bash
# Distro-agnostic elementary OS Pantheon 8 (Gala / Wingpanel) gsettings setup
# Applies fonts, icon theme, single-tap Super overview,
# primary-only workspaces, Win+1..9 workspaces, Win+F1..F9 dock, Win+~ new workspace,
# and custom Super shortcuts. (Set IDLE_DELAY=<seconds> to opt into changing idle-delay.)

set -euo pipefail

IDLE_DELAY="${IDLE_DELAY:-}"

if ! command -v gsettings >/dev/null 2>&1; then
    echo "Error: gsettings not found." >&2
    exit 1
fi

has_schema() {
    gsettings list-schemas | grep -qx "$1"
}

has_key() {
    local schema="$1" key="$2"
    has_schema "$schema" && gsettings list-keys "$schema" 2>/dev/null | grep -qx "$key"
}

has_writable_key() {
    local schema="$1" key="$2"
    has_key "$schema" "$key" && [[ "$(gsettings writable "$schema" "$key" 2>/dev/null || echo false)" == "true" ]]
}

has_font() {
    local family="$1"
    command -v fc-list >/dev/null 2>&1 \
        && fc-list : family 2>/dev/null | tr ',' '\n' | sed 's/^ *//; s/ *$//' | grep -Fixq "$family"
}

pick_font() {
    local fallback="$1"
    shift
    local cand
    for cand in "$@"; do
        if has_font "$cand"; then
            printf '%s' "$cand"
            return 0
        fi
    done
    printf '%s' "$fallback"
}

icon_theme_exists() {
    local theme="$1"
    local xdg_data="${XDG_DATA_HOME:-$HOME/.local/share}"
    [[ -d "${xdg_data}/icons/${theme}" || -d "/usr/share/icons/${theme}" || -d "/usr/local/share/icons/${theme}" ]]
}

resolve_icon_theme() {
    if [[ -n "${ICON_THEME:-}" ]]; then
        printf '%s' "$ICON_THEME"
        return 0
    fi
    local current=""
    current="$(gsettings get org.gnome.desktop.interface icon-theme 2>/dev/null | tr -d "'" || true)"
    if [[ "$current" == "elementary-pantheon-milo" || "$current" == "elementary-pantheon-plus" ]] && icon_theme_exists "$current"; then
        printf '%s' "$current"
        return 0
    fi
    local cand
    for cand in elementary-pantheon-milo elementary-pantheon-plus elementary; do
        if icon_theme_exists "$cand"; then
            printf '%s' "$cand"
            return 0
        fi
    done
    printf 'elementary'
}

ICON_THEME="$(resolve_icon_theme)"
UI_FONT_FAMILY="${UI_FONT_FAMILY:-$(pick_font "Sans" "IBM Plex Sans" "Inter" "Noto Sans" "DejaVu Sans")}"
MONO_FONT_FAMILY="${MONO_FONT_FAMILY:-$(pick_font "Monospace" "Maple Mono NF CN" "IBM Plex Mono" "JetBrains Mono" "Noto Sans Mono" "DejaVu Sans Mono")}"
UI_FONT="${UI_FONT:-${UI_FONT_FAMILY} 10}"
MONO_FONT="${MONO_FONT:-${MONO_FONT_FAMILY} 10}"
TITLEBAR_FONT="${TITLEBAR_FONT:-${UI_FONT_FAMILY} Bold 11}"

echo "==> Applying system & Pantheon fonts (${UI_FONT}, ${MONO_FONT}) & dark-mode defaults..."
gsettings set org.gnome.desktop.interface font-name "$UI_FONT"
gsettings set org.gnome.desktop.interface document-font-name "$UI_FONT"
gsettings set org.gnome.desktop.interface monospace-font-name "$MONO_FONT"
gsettings set org.gnome.desktop.interface font-hinting 'slight'
gsettings set org.gnome.desktop.wm.preferences titlebar-font "$TITLEBAR_FONT"
gsettings set org.gnome.desktop.wm.preferences button-layout ':minimize,maximize,close'
gsettings set org.gnome.desktop.wm.preferences audible-bell false

if has_schema io.elementary.terminal.settings; then
    gsettings set io.elementary.terminal.settings font "$MONO_FONT"
fi

if has_schema io.elementary.code.settings; then
    gsettings set io.elementary.code.settings font "$MONO_FONT"
    gsettings set io.elementary.code.settings use-system-font true
    gsettings set io.elementary.code.settings style-scheme 'elementary-dark'
    gsettings set io.elementary.code.settings prefer-dark-style true
fi

if has_key io.elementary.desktop.quick-settings show-a11y; then
    gsettings set io.elementary.desktop.quick-settings show-a11y false
fi

if has_key io.elementary.settings-daemon.datetime week-start-day-name; then
    gsettings set io.elementary.settings-daemon.datetime week-start-day-name 'monday'
fi

echo "==> Applying icon theme (${ICON_THEME})..."
gsettings set org.gnome.desktop.interface icon-theme "$ICON_THEME"

echo "==> Configuring Qt5/Qt6 GTK3 platform theme integration..."
mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/environment.d"
cat > "${XDG_CONFIG_HOME:-$HOME/.config}/environment.d/30-pantheon-theme.conf" <<'EOF'
# Unify Qt5 & Qt6 applications with Pantheon 8 GTK3 theme, colors, fonts, and icon pack
QT_QPA_PLATFORMTHEME=gtk3
EOF
if command -v systemctl >/dev/null 2>&1; then
    systemctl --user set-environment QT_QPA_PLATFORMTHEME=gtk3 2>/dev/null || true
fi

if [[ -n "$IDLE_DELAY" ]] && has_key org.gnome.desktop.session idle-delay; then
    echo "==> Configuring session idle delay (${IDLE_DELAY}s)..."
    gsettings set org.gnome.desktop.session idle-delay "$IDLE_DELAY"
fi

echo "==> Configuring single-tap Super -> Multitasking Overview & primary-only workspaces..."
if has_writable_key org.gnome.mutter overlay-key; then
    gsettings set org.gnome.mutter overlay-key 'Super_L'
fi
if has_writable_key org.gnome.mutter workspaces-only-on-primary; then
    gsettings set org.gnome.mutter workspaces-only-on-primary true
fi
if has_writable_key org.gnome.mutter.wayland xwayland-scaling-factor; then
    # Keep Mutter's native auto HiDPI XWayland scaling (2x on 1.25x fractional displays)
    # for razor-sharp Fcitx5 ClassicUI text; cursor tracking is handled by gala-kimpanel
    # or input/fcitx5-xwayland-scale/build-fcitx5-xwayland-scale.sh
    gsettings set org.gnome.mutter.wayland xwayland-scaling-factor 0.0
elif has_writable_key org.gnome.mutter xwayland-scaling-factor; then
    gsettings set org.gnome.mutter xwayland-scaling-factor 0.0
fi
if has_schema io.elementary.desktop.wm.behavior; then
    gsettings set io.elementary.desktop.wm.behavior overlay-action \
        'dbus-send --session --dest=org.pantheon.gala --print-reply /org/pantheon/gala org.pantheon.gala.PerformAction int32:1'
    if has_key io.elementary.desktop.wm.behavior enable-hotcorners-in-fullscreen; then
        gsettings set io.elementary.desktop.wm.behavior enable-hotcorners-in-fullscreen true
    fi
fi

echo "==> Clearing Super+Space input-source conflict..."
gsettings set org.gnome.desktop.wm.keybindings switch-input-source "[]"
gsettings set org.gnome.desktop.wm.keybindings switch-input-source-backward "[]"
if has_schema io.elementary.desktop.wm.keybindings; then
    gsettings set io.elementary.desktop.wm.keybindings switch-input-source "[]"
    gsettings set io.elementary.desktop.wm.keybindings switch-input-source-backward "[]"
fi

echo "==> Applying built-in Super shortcuts (Q / W / E / D / Space) & clearing screenshot conflicts..."
# 1. Super+Q -> Close Window
gsettings set org.gnome.desktop.wm.keybindings close "['<Super>q', '<Alt>F4']"

# 1b. Super+D -> Show Desktop
gsettings set org.gnome.desktop.wm.keybindings show-desktop "['<Super>d']"

# 1c. Clear built-in screenshot bindings so Print / Shift+Print route cleanly to pantheon-snip-trigger
if has_schema io.elementary.desktop.wm.keybindings; then
    gsettings set io.elementary.desktop.wm.keybindings screenshot "[]"
    gsettings set io.elementary.desktop.wm.keybindings area-screenshot "[]"
    gsettings set io.elementary.desktop.wm.keybindings interactive-screenshot "[]"
fi

# 2. Super+W -> Web Browser
gsettings set org.gnome.settings-daemon.plugins.media-keys www "['<Super>w', 'XF86WWW']"
if has_key org.gnome.settings-daemon.plugins.media-keys www-static; then
    gsettings set org.gnome.settings-daemon.plugins.media-keys www-static "[]"
fi

# 3. Super+E -> Files (Home)
gsettings set org.gnome.settings-daemon.plugins.media-keys home "['<Super>e', 'XF86Explorer']"
if has_key org.gnome.settings-daemon.plugins.media-keys home-static; then
    gsettings set org.gnome.settings-daemon.plugins.media-keys home-static "[]"
fi

# 4. Applications Menu -> Alt+F2 (Super+Space freed for Pop!_OS-style pantheon-launcher)
gsettings set org.gnome.desktop.wm.keybindings panel-main-menu "[]"
if has_schema io.elementary.desktop.wm.keybindings; then
    gsettings set io.elementary.desktop.wm.keybindings panel-main-menu "['<Alt>F2']"
fi
if has_schema io.elementary.desktop.wm.behavior; then
    gsettings set io.elementary.desktop.wm.behavior panel-main-menu-action \
        'gdbus call --session --dest org.elementary.wingpanel --object-path /org/elementary/wingpanel --method org.gtk.Actions.Activate toggle-indicator "[<'\''app-launcher'\''>]" "{}"'
fi

echo "==> Configuring Workspace (Super+1..9), Dock (Super+F1..F9), and New Workspace (Super+~)..."
# Clear <Super>F1 conflict from Help media key
gsettings set org.gnome.settings-daemon.plugins.media-keys help "[]"

# Rebind Dock slots 1..9 to Super+F1..F9 (schema defines launch-dock-1..9)
# Small delay avoids async ShellKeyGrabber race in io.elementary.dock
if has_schema io.elementary.dock.keybindings; then
    for i in $(seq 1 9); do
        gsettings set io.elementary.dock.keybindings "launch-dock-${i}" "['<Super>F${i}']"
        sleep 0.1
    done
fi

# Clear GNOME Shell <Super>1..9 bindings if schema is installed
if has_schema org.gnome.shell.keybindings; then
    for i in $(seq 1 9); do
        gsettings set org.gnome.shell.keybindings "switch-to-application-${i}" "[]"
    done
fi

# Bind Super+1..9 -> Virtual Workspaces 1..9
for i in $(seq 1 9); do
    gsettings set org.gnome.desktop.wm.keybindings "switch-to-workspace-${i}" "['<Super>${i}']"
done

# Free Super+grave (~) from switch-group (keep Alt+Above_Tab for same-app window switching)
gsettings set org.gnome.desktop.wm.keybindings switch-group "['<Alt>Above_Tab']"
gsettings set org.gnome.desktop.wm.keybindings switch-group-backward "['<Shift><Alt>Above_Tab']"

# Bind Super+grave (~) -> New Workspace (trailing dynamic workspace)
gsettings set org.gnome.desktop.wm.keybindings switch-to-workspace-last "['<Super>grave', '<Super>End', '<Super>0']"
if has_schema io.elementary.desktop.wm.keybindings; then
    gsettings set io.elementary.desktop.wm.keybindings switch-to-workspace-last "['<Super>grave', '<Super>End', '<Super>0']"
fi

echo "==> Applying custom Super shortcuts (Space / T / Return / V / Shift+S)..."
# 8. Super+Shift+S -> Snipaste Screenshot (compositor-native trigger w/ fallback)
if [[ -x "/usr/local/bin/pantheon-snip-trigger" ]]; then
    SNIP_CMD='/usr/local/bin/pantheon-snip-trigger'
else
    SNIP_CMD="${HOME}/.local/bin/pantheon-snip"
fi

# Pantheon 8's active shortcut daemon uses io.elementary.settings-daemon.applications.
# NOTE:
#  1. pantheon-settings-daemon 8.5.0 has an upstream OOB bug where it indexes the
#     application-shortcuts array by the flat GrabAccelerators result index; each tuple
#     MUST contain strictly ONE accelerator in its `as` list or settings-daemon segfaults.
#  2. If org.gnome.settings-daemon.plugins.media-keys custom-keybindings is also populated,
#     io.elementary.settings-daemon migrates and appends duplicates on next login, so clear
#     custom-keybindings when application-shortcuts is available.
if has_key io.elementary.settings-daemon.applications application-shortcuts; then
    gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "[]"
    gsettings set io.elementary.settings-daemon.applications application-shortcuts "[
      (1, '/usr/local/bin/pantheon-launcher-trigger', @a{sv} {}, ['<Super>space']),
      (1, 'io.elementary.terminal', {}, ['<Super>t']),
      (1, 'io.elementary.terminal', {}, ['<Super>Return']),
      (1, '${HOME}/.local/bin/pantheon-clip-ui', {}, ['<Super>v']),
      (1, '${SNIP_CMD}', {}, ['<Super><Shift>s']),
      (1, '${SNIP_CMD}', {}, ['Print']),
      (1, '${SNIP_CMD}', {}, ['<Shift>Print']),
      (1, 'io.elementary.settings', {}, ['<Super>i']),
      (1, 'io.elementary.monitor', {}, ['<Control><Shift>Escape'])
    ]"
else
    CUSTOM_BASE="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings"
    gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "[
      '${CUSTOM_BASE}/custom0/',
      '${CUSTOM_BASE}/custom1/',
      '${CUSTOM_BASE}/custom2/',
      '${CUSTOM_BASE}/custom3/',
      '${CUSTOM_BASE}/custom4/'
    ]"

    set_custom() {
        local idx="$1" name="$2" binding="$3" command="$4"
        local schema="org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:${CUSTOM_BASE}/custom${idx}/"
        gsettings set "$schema" name "$name"
        gsettings set "$schema" binding "$binding"
        gsettings set "$schema" command "$command"
    }

    # 5. Super+T -> Terminal
    set_custom 0 'Terminal (Super+T)' '<Super>t' 'io.elementary.terminal'
    # 6. Super+Return -> Terminal
    set_custom 1 'Terminal (Super+Enter)' '<Super>Return' 'io.elementary.terminal'
    # 7. Super+V -> Clipboard Manager
    set_custom 2 'Clipboard Manager' '<Super>v' "${HOME}/.local/bin/pantheon-clip-ui"
    # 8. Super+Shift+S -> Snipaste Screenshot
    set_custom 3 'Snipaste Screenshot' '<Super><Shift>s' "$SNIP_CMD"
    # 9. Super+Space -> Pop!_OS-style Pantheon Launcher
    set_custom 4 'Pantheon Launcher (Super+Space)' '<Super>space' '/usr/local/bin/pantheon-launcher-trigger'
fi

echo "==> Done! Active summary:"
printf '  font-name:       %s\n' "$(gsettings get org.gnome.desktop.interface font-name)"
printf '  monospace-font:  %s\n' "$(gsettings get org.gnome.desktop.interface monospace-font-name)"
printf '  titlebar-font:   %s\n' "$(gsettings get org.gnome.desktop.wm.preferences titlebar-font)"
printf '  icon-theme:      %s\n' "$(gsettings get org.gnome.desktop.interface icon-theme)"
if has_key org.gnome.desktop.session idle-delay; then
    printf '  idle-delay:      %s\n' "$(gsettings get org.gnome.desktop.session idle-delay)"
fi
if has_schema org.gnome.mutter; then
    printf '  workspaces-only-on-primary: %s\n' "$(gsettings get org.gnome.mutter workspaces-only-on-primary)"
fi
if has_key org.gnome.mutter.wayland xwayland-scaling-factor; then
    printf '  xwayland-scaling-factor:    %s\n' "$(gsettings get org.gnome.mutter.wayland xwayland-scaling-factor)"
fi
if has_schema io.elementary.desktop.wm.behavior; then
    printf '  overlay-action:  %s\n' "$(gsettings get io.elementary.desktop.wm.behavior overlay-action)"
    if has_key io.elementary.desktop.wm.behavior enable-hotcorners-in-fullscreen; then
        printf '  hotcorners-fs:   %s\n' "$(gsettings get io.elementary.desktop.wm.behavior enable-hotcorners-in-fullscreen)"
    fi
fi
printf '  close:           %s\n' "$(gsettings get org.gnome.desktop.wm.keybindings close)"
printf '  www:             %s\n' "$(gsettings get org.gnome.settings-daemon.plugins.media-keys www)"
printf '  home:            %s\n' "$(gsettings get org.gnome.settings-daemon.plugins.media-keys home)"
if has_schema io.elementary.desktop.wm.keybindings; then
    printf '  panel-main-menu: %s\n' "$(gsettings get io.elementary.desktop.wm.keybindings panel-main-menu)"
    printf '  workspace-last:  %s\n' "$(gsettings get io.elementary.desktop.wm.keybindings switch-to-workspace-last)"
fi
printf '  workspace-1..9:  %s .. %s\n' \
    "$(gsettings get org.gnome.desktop.wm.keybindings switch-to-workspace-1)" \
    "$(gsettings get org.gnome.desktop.wm.keybindings switch-to-workspace-9)"
if has_schema io.elementary.dock.keybindings; then
    printf '  dock-1..9:       %s .. %s\n' \
        "$(gsettings get io.elementary.dock.keybindings launch-dock-1)" \
        "$(gsettings get io.elementary.dock.keybindings launch-dock-9)"
fi
