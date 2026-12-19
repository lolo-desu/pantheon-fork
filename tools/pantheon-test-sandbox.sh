#!/usr/bin/env bash
# pantheon-test-sandbox.sh — Fully isolated nested Pantheon desktop test sandbox
#
# Runs an independent Gala + Wingpanel + Dock session inside Xvfb (invisible headless X11),
# Xephyr (single nested X11 window), or headless Wayland, with its own D-Bus session bus,
# XDG_CONFIG_HOME, XDG_RUNTIME_DIR, and dconf store — ZERO impact on the host desktop!
#
# Usage:
#   pantheon-test-sandbox.sh start [--mode xvfb|xephyr|wayland] [--display :99] [--size 1600x960]
#   pantheon-test-sandbox.sh exec <command...>
#   pantheon-test-sandbox.sh screenshot <output.png> [WxH+X+Y]
#   pantheon-test-sandbox.sh status
#   pantheon-test-sandbox.sh stop [--display :99]

set -euo pipefail

CMD="${1:-help}"
shift || true

MODE="xvfb"
DISP=":99"
SIZE="1600x960"

parse_opts() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --mode) MODE="$2"; shift 2 ;;
            --display) DISP="$2"; shift 2 ;;
            --size) SIZE="$2"; shift 2 ;;
            *) break ;;
        esac
    done
    REMAINING_ARGS=("$@")
}

sandbox_dir() {
    local clean="${DISP#:}"
    echo "/tmp/pantheon-sandbox-${USER}-${clean}"
}

load_env() {
    local sdir
    sdir="$(sandbox_dir)"
    if [[ ! -f "${sdir}/env.sh" ]]; then
        echo "Sandbox for ${DISP} is not running (${sdir}/env.sh missing)." >&2
        exit 1
    fi
    # shellcheck disable=SC1090
    source "${sdir}/env.sh"
}

cmd_stop() {
    local sdir
    sdir="$(sandbox_dir)"
    if [[ -f "${sdir}/pids" ]]; then
        # Kill in reverse order
        tac "${sdir}/pids" 2>/dev/null | while read -r pid; do
            [[ -n "$pid" ]] && kill -TERM "$pid" 2>/dev/null || true
        done
        # Also terminate any D-Bus-activated sandbox helpers (e.g., appcenter, notifications)
        for p in /proc/[0-9]*; do
            local pid="${p#/proc/}"
            [[ "$pid" == "$$" ]] && continue
            if grep -qz "XDG_RUNTIME_DIR=${sdir}/runtime" "${p}/environ" 2>/dev/null; then
                kill -TERM "$pid" 2>/dev/null || true
            fi
        done
        sleep 0.5
        tac "${sdir}/pids" 2>/dev/null | while read -r pid; do
            [[ -n "$pid" ]] && kill -KILL "$pid" 2>/dev/null || true
        done
        for p in /proc/[0-9]*; do
            local pid="${p#/proc/}"
            [[ "$pid" == "$$" ]] && continue
            if grep -qz "XDG_RUNTIME_DIR=${sdir}/runtime" "${p}/environ" 2>/dev/null; then
                kill -KILL "$pid" 2>/dev/null || true
            fi
        done
    fi
    rm -rf "$sdir"
    echo "Stopped and cleaned sandbox (${DISP})."
}

cmd_start() {
    local sdir
    sdir="$(sandbox_dir)"

    if [[ -f "${sdir}/env.sh" ]]; then
        cmd_stop >/dev/null 2>&1 || true
    fi

    mkdir -p "${sdir}/runtime" "${sdir}/config" "${sdir}/cache" "${sdir}/data" "${sdir}/logs"
    chmod 700 "${sdir}/runtime"
    : > "${sdir}/pids"

    # Seed isolated config copies from host (read-only copy; never mutates host ~/.config)
    for sub in pantheon-plus gtk-3.0 gtk-4.0; do
        if [[ -d "${HOME}/.config/${sub}" ]]; then
            cp -a "${HOME}/.config/${sub}" "${sdir}/config/${sub}"
        fi
    done
    if [[ -f "${HOME}/.config/gala-rounded-corners.conf" ]]; then
        cp -a "${HOME}/.config/gala-rounded-corners.conf" "${sdir}/config/gala-rounded-corners.conf"
    fi
    # Share read-only icon theme & desktop entries via symlink
    mkdir -p "${sdir}/data"
    for sub in icons applications themes; do
        if [[ -d "${HOME}/.local/share/${sub}" ]]; then
            ln -sfn "${HOME}/.local/share/${sub}" "${sdir}/data/${sub}"
        fi
    done

    # Start isolated D-Bus session daemon with sandbox XDG_* & keyfile GSettings backend
    # so D-Bus-activated services (like dconf-service) can NEVER touch host ~/.config/dconf/user!
    local dbus_addr dbus_pid
    dbus_addr=$(env \
        XDG_RUNTIME_DIR="${sdir}/runtime" \
        XDG_CONFIG_HOME="${sdir}/config" \
        XDG_CACHE_HOME="${sdir}/cache" \
        XDG_DATA_HOME="${sdir}/data" \
        GSETTINGS_BACKEND="keyfile" \
        dbus-daemon --session --fork --print-address=1 --print-pid=3 \
        3>"${sdir}/dbus.pid" 2>"${sdir}/logs/dbus.log")
    dbus_pid=$(cat "${sdir}/dbus.pid")
    echo "$dbus_pid" >> "${sdir}/pids"

    local display_pid=""
    local wayland_disp=""

    if [[ "$MODE" == "xvfb" ]]; then
        Xvfb "$DISP" -screen 0 "${SIZE}x24" -ac +extension GLX +extension RANDR +extension COMPOSITE +extension DAMAGE -noreset \
            >"${sdir}/logs/xserver.log" 2>&1 &
        display_pid=$!
        echo "$display_pid" >> "${sdir}/pids"
    elif [[ "$MODE" == "xephyr" ]]; then
        # Inherit host DISPLAY only to render the single Xephyr window
        local host_disp="${DISPLAY:-:0}"
        DISPLAY="$host_disp" Xephyr "$DISP" -screen "$SIZE" -ac +extension GLX +extension RANDR +extension COMPOSITE +extension DAMAGE -resizeable -title "Pantheon Plus Test Sandbox (${DISP})" \
            >"${sdir}/logs/xserver.log" 2>&1 &
        display_pid=$!
        echo "$display_pid" >> "${sdir}/pids"
    elif [[ "$MODE" == "wayland" ]]; then
        wayland_disp="pantheon-sandbox-${DISP#:}"
    else
        echo "Unknown mode: $MODE (use xvfb, xephyr, or wayland)" >&2
        cmd_stop >/dev/null 2>&1 || true
        exit 1
    fi

    if [[ "$MODE" != "wayland" ]]; then
        # Wait for X socket
        local sock="/tmp/.X11-unix/X${DISP#:}"
        for _ in $(seq 1 40); do
            [[ -S "$sock" ]] && break
            sleep 0.1
        done
        if [[ ! -S "$sock" ]]; then
            echo "X server failed to start on ${DISP}. See ${sdir}/logs/xserver.log" >&2
            cat "${sdir}/logs/xserver.log" >&2 || true
            cmd_stop >/dev/null 2>&1 || true
            exit 1
        fi
    fi

    cat > "${sdir}/env.sh" << EOF
export SANDBOX_MODE="${MODE}"
export SANDBOX_DIR="${sdir}"
export DISPLAY="${DISP}"
unset XAUTHORITY
export WAYLAND_DISPLAY="${wayland_disp}"
export DBUS_SESSION_BUS_ADDRESS="${dbus_addr}"
export XDG_RUNTIME_DIR="${sdir}/runtime"
export XDG_CONFIG_HOME="${sdir}/config"
export XDG_CACHE_HOME="${sdir}/cache"
export XDG_DATA_HOME="${sdir}/data"
export GSETTINGS_BACKEND="keyfile"
export XDG_CURRENT_DESKTOP="Pantheon"
export XDG_SESSION_DESKTOP="pantheon"
export XDG_SESSION_TYPE="$([ "$MODE" = "wayland" ] && echo wayland || echo x11)"
export LIBGL_ALWAYS_SOFTWARE=1
export GALLIUM_DRIVER=llvmpipe
export CLUTTER_BACKEND="$([ "$MODE" = "wayland" ] && echo wayland || echo x11)"
export GDK_BACKEND="$([ "$MODE" = "wayland" ] && echo wayland || echo x11)"
EOF

    # shellcheck disable=SC1090
    source "${sdir}/env.sh"

    # Seed isolated dconf preferences inside sandbox without touching host dconf
    gsettings set org.gnome.desktop.interface icon-theme 'elementary-pantheon-milo' 2>/dev/null || true
    gsettings set org.gnome.desktop.interface gtk-theme 'io.elementary.stylesheet.blueberry' 2>/dev/null || true
    gsettings set org.gnome.desktop.interface font-name 'IBM Plex Sans SC Medium 10' 2>/dev/null || true
    gsettings set org.gnome.desktop.wm.preferences button-layout 'close:maximize' 2>/dev/null || true
    gsettings set io.elementary.dock autohide-mode 'none' 2>/dev/null || \
        gsettings set io.elementary.dock hide-mode 'none' 2>/dev/null || true
    # Seed valid installed pinned launchers for Dock testing
    local launchers=()
    for d in io.elementary.files.desktop io.elementary.terminal.desktop io.elementary.code.desktop io.elementary.music.desktop io.elementary.calculator.desktop; do
        if [[ -f "/usr/share/applications/${d}" ]]; then
            launchers+=("'${d}'")
        fi
    done
    if [[ ${#launchers[@]} -gt 0 ]]; then
        local joined
        joined=$(IFS=,; echo "[${launchers[*]}]")
        gsettings set io.elementary.dock launchers "$joined" 2>/dev/null || true
    fi

    # Start Gala inside sandbox (only pass --sm-disable if this Gala build supports it)
    local sm_args=()
    if gala --help 2>&1 | grep -q -- '--sm-disable'; then
        sm_args+=(--sm-disable)
    fi
    if [[ "$MODE" == "wayland" ]]; then
        # Headless Mutter/Gala must not inherit DISPLAY / WAYLAND_DISPLAY / CLUTTER_BACKEND=wayland
        env -u DISPLAY -u WAYLAND_DISPLAY -u CLUTTER_BACKEND -u GDK_BACKEND \
            gala --wayland --headless --virtual-monitor "${SIZE}@60" --wayland-display "$wayland_disp" "${sm_args[@]}" \
            >"${sdir}/logs/gala.log" 2>&1 &
    else
        gala --x11 --display="$DISP" "${sm_args[@]}" \
            >"${sdir}/logs/gala.log" 2>&1 &
    fi
    local gala_pid=$!
    echo "$gala_pid" >> "${sdir}/pids"

    # Wait for Gala DesktopIntegration D-Bus object on the isolated bus
    for _ in $(seq 1 50); do
        if gdbus introspect --session --dest org.pantheon.gala --object-path /org/pantheon/gala/DesktopInterface >/dev/null 2>&1; then
            break
        fi
        sleep 0.2
    done

    # Record any Gala-spawned daemons on our isolated bus; restart Dock once if needed so it binds DesktopIntegration
    sleep 1.2
    local dock_pids
    dock_pids=$(pgrep -f "io.elementary.dock" || true)
    for dp in $dock_pids; do
        if grep -qz "DBUS_SESSION_BUS_ADDRESS=${dbus_addr}" "/proc/${dp}/environ" 2>/dev/null; then
            kill -TERM "$dp" 2>/dev/null || true
        fi
    done
    sleep 1.6

    # Track all sandbox session processes for clean shutdown
    for proc_pat in "io.elementary.wingpanel" "io.elementary.dock" "gala-daemon"; do
        for p in $(pgrep -f "$proc_pat" || true); do
            if grep -qz "DBUS_SESSION_BUS_ADDRESS=${dbus_addr}" "/proc/${p}/environ" 2>/dev/null; then
                echo "$p" >> "${sdir}/pids"
            fi
        done
    done

    echo "Pantheon sandbox ready: mode=${MODE} display=${DISP} size=${SIZE} dir=${sdir}"
}

cmd_exec() {
    load_env
    exec "$@"
}

cmd_screenshot() {
    load_env
    local out="${1:?Usage: screenshot <out.png> [geometry]}"
    local geom="${2:-}"
    if [[ "$SANDBOX_MODE" == "wayland" ]]; then
        echo "Screenshot helper uses maim (X11/Xvfb/Xephyr mode)." >&2
        exit 1
    fi
    if [[ -n "$geom" ]]; then
        maim -g "$geom" "$out"
    else
        maim "$out"
    fi
    echo "Saved sandbox screenshot: $out"
}

cmd_status() {
    local sdir
    sdir="$(sandbox_dir)"
    if [[ ! -f "${sdir}/env.sh" ]]; then
        echo "Sandbox (${DISP}) is NOT running."
        exit 1
    fi
    # shellcheck disable=SC1090
    source "${sdir}/env.sh"
    echo "Sandbox (${DISP}) mode=${SANDBOX_MODE} dir=${sdir}"
    while read -r pid; do
        if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
            ps -p "$pid" -o pid=,comm=,args=
        fi
    done < "${sdir}/pids"
}

case "$CMD" in
    start)
        parse_opts "$@"
        cmd_start
        ;;
    stop)
        parse_opts "$@"
        cmd_stop
        ;;
    status)
        parse_opts "$@"
        cmd_status
        ;;
    exec)
        # Allow optional --display before command
        if [[ "${1:-}" == "--display" ]]; then
            DISP="$2"
            shift 2
        fi
        cmd_exec "$@"
        ;;
    screenshot)
        if [[ "${1:-}" == "--display" ]]; then
            DISP="$2"
            shift 2
        fi
        cmd_screenshot "$@"
        ;;
    *)
        sed -n '2,15p' "$0"
        ;;
esac
