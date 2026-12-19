#!/usr/bin/env bash
set -euo pipefail

# Unified builder for pantheon-fork (monorepo Pantheon 8.x desktop fork).
# Compiles all forked core/ components, Gala & Wingpanel plugins, bundled apps,
# themes, and optional Fcitx5 addon into a single coherent staging DESTDIR or prefix.
# Zero .patch files, zero runtime package-manager hooks.

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/distro.sh
source "${REPO_ROOT}/lib/distro.sh"

PREFIX="/usr"
LIBDIR="${MESON_LIBDIR}"
BUILD_ROOT="${REPO_ROOT}/build"
DESTDIR_PATH="${DESTDIR:-}"
ONLY=""
BUILD_FCITX5=1
INSTALL_MODE=0

usage() {
    cat <<EOF
Usage: $0 [options]

Options:
  --prefix DIR       Install prefix (default: /usr)
  --libdir DIR       Relative libdir under prefix (default: auto-detected '${MESON_LIBDIR}')
  --build-dir DIR    Build directory root (default: ./build)
  --destdir DIR      Stage entire fork into DIR (default: \$DESTDIR or ./build/stage)
  --install          Install staged files into / (requires sudo if non-root)
  --only LIST        Comma-separated subset of targets (core,plugins,apps,assets,fcitx5 or component names)
  --skip-fcitx5      Skip building optional fcitx5 ibusxwaylandscale addon
  -h, --help         Show this help
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --prefix=*) PREFIX="${1#*=}"; shift ;;
        --prefix) PREFIX="$2"; shift 2 ;;
        --libdir=*) LIBDIR="${1#*=}"; shift ;;
        --libdir) LIBDIR="$2"; shift 2 ;;
        --build-dir=*) BUILD_ROOT="${1#*=}"; shift ;;
        --build-dir) BUILD_ROOT="$2"; shift 2 ;;
        --destdir=*) DESTDIR_PATH="${1#*=}"; shift ;;
        --destdir) DESTDIR_PATH="$2"; shift 2 ;;
        --install) INSTALL_MODE=1; shift ;;
        --only=*) ONLY="${1#*=}"; shift ;;
        --only) ONLY="$2"; shift 2 ;;
        --skip-fcitx5) BUILD_FCITX5=0; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

mkdir -p "$BUILD_ROOT"
if [[ -z "$DESTDIR_PATH" ]]; then
    DESTDIR_PATH="${BUILD_ROOT}/stage"
fi
mkdir -p "$DESTDIR_PATH"
DESTDIR_PATH="$(cd "$DESTDIR_PATH" && pwd)"
BUILD_ROOT="$(cd "$BUILD_ROOT" && pwd)"

STAGE_PREFIX="${DESTDIR_PATH}${PREFIX}"

# Ensure downstream plugins/apps resolve our freshly built core/gala & core/wingpanel first.
export PKG_CONFIG_PATH="${STAGE_PREFIX}/${LIBDIR}/pkgconfig:${STAGE_PREFIX}/share/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
export XDG_DATA_DIRS="${STAGE_PREFIX}/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
export GI_TYPELIB_PATH="${STAGE_PREFIX}/${LIBDIR}/girepository-1.0${GI_TYPELIB_PATH:+:$GI_TYPELIB_PATH}"
export LD_LIBRARY_PATH="${STAGE_PREFIX}/${LIBDIR}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

want() {
    local group="$1"
    local name="$2"
    if [[ -z "$ONLY" ]]; then
        return 0
    fi
    [[ ",${ONLY}," == *",${group},"* || ",${ONLY}," == *",${name},"* ]]
}

meson_build_stage() {
    local group="$1"
    local name="$2"
    local src="$3"
    shift 3

    if ! want "$group" "$name"; then
        return 0
    fi

    local bdir="${BUILD_ROOT}/${name}"
    echo ""
    echo "==> [${group}] Building ${name}..."
    rm -rf "$bdir"
    meson setup "$bdir" "$src" \
        --prefix="$PREFIX" \
        --libdir="$LIBDIR" \
        --libexecdir="$LIBDIR" \
        --sbindir=bin \
        --buildtype=release \
        -Db_pie=true \
        "$@"
    meson compile -C "$bdir"
    meson install -C "$bdir" --destdir "$DESTDIR_PATH"
}

echo "==> pantheon-fork unified build"
echo "    Distro:   ${DISTRO_PRETTY} (${DISTRO_FAMILY})"
echo "    Prefix:   ${PREFIX} (libdir=${LIBDIR})"
echo "    BuildDir: ${BUILD_ROOT}"
echo "    DestDir:  ${DESTDIR_PATH}"

# ---------------------------------------------------------------------------
# 1. Core forked Pantheon components (ordered by dependency)
# ---------------------------------------------------------------------------
meson_build_stage core gala                  "${REPO_ROOT}/core/gala"                  --auto-features=enabled
meson_build_stage core wingpanel             "${REPO_ROOT}/core/wingpanel"             --auto-features=enabled
meson_build_stage core dock                  "${REPO_ROOT}/core/dock"                  --auto-features=enabled
meson_build_stage core notifications         "${REPO_ROOT}/core/notifications"         --auto-features=enabled
meson_build_stage core portals               "${REPO_ROOT}/core/portals"               --auto-features=enabled
meson_build_stage core pantheon-agent-polkit "${REPO_ROOT}/core/pantheon-agent-polkit" --auto-features=enabled
meson_build_stage core panel-datetime        "${REPO_ROOT}/core/panel-datetime"        --auto-features=enabled
meson_build_stage core panel-sound           "${REPO_ROOT}/core/panel-sound"           --auto-features=enabled

# Make staged pkg-config files resolve headers/libs inside DESTDIR during in-tree plugin builds
# while keeping install-time directory variables (like indicatorsdir) free of DESTDIR so
# `meson install --destdir` never double-prefixes them.
for pc in "${STAGE_PREFIX}/${LIBDIR}/pkgconfig/"*.pc; do
    [[ -f "$pc" ]] || continue
    if grep -q "^prefix=${PREFIX}\$" "$pc"; then
        sed -i "s|^prefix=${PREFIX}\$|prefix=${DESTDIR_PATH}${PREFIX}|" "$pc"
        sed -i "s|^indicatorsdir=\${libdir}/|indicatorsdir=${PREFIX}/${LIBDIR}/|" "$pc"
        sed -i "s|^indicatorsdir=${DESTDIR_PATH}${PREFIX}/|indicatorsdir=${PREFIX}/|" "$pc"
    fi
done

# ---------------------------------------------------------------------------
# 2. Native Gala & Wingpanel plugins
# ---------------------------------------------------------------------------
meson_build_stage plugins gala-kimpanel            "${REPO_ROOT}/plugins/gala-kimpanel"
meson_build_stage plugins gala-rounded-corners     "${REPO_ROOT}/plugins/gala-rounded-corners"
meson_build_stage plugins gala-snip                "${REPO_ROOT}/plugins/gala-snip"
meson_build_stage plugins gala-pop-shell           "${REPO_ROOT}/plugins/gala-pop-shell"
meson_build_stage plugins wingpanel-tray           "${REPO_ROOT}/plugins/wingpanel-tray"
meson_build_stage plugins wingpanel-control-center "${REPO_ROOT}/plugins/wingpanel-control-center"

# ---------------------------------------------------------------------------
# 3. Companion native apps & Switchboard settings panel
# ---------------------------------------------------------------------------
if want apps pantheon-launcher && pkg-config --exists pantheon-wayland-1 2>/dev/null; then
    meson_build_stage apps pantheon-launcher "${REPO_ROOT}/apps/pantheon-launcher"
elif want apps pantheon-launcher; then
    echo "==> [apps] Skipping pantheon-launcher (pantheon-wayland-1 dev package not found)"
fi

if want apps switchboard-plug-pantheon-plus && pkg-config --exists switchboard-3 2>/dev/null; then
    meson_build_stage apps switchboard-plug-pantheon-plus "${REPO_ROOT}/apps/switchboard-plug-pantheon-plus"
elif want apps switchboard-plug-pantheon-plus; then
    echo "==> [apps] Skipping switchboard-plug-pantheon-plus (switchboard-3 dev package not found)"
fi

if want apps pantheon-desktop-tools; then
    echo ""
    echo "==> [apps] Staging Python/GTK4 desktop tools..."
    install -Dm755 "${REPO_ROOT}/apps/pantheon-plus-gui/pantheon-plus"     "${STAGE_PREFIX}/bin/pantheon-plus"
    install -Dm755 "${REPO_ROOT}/apps/pantheon-plus-gui/pantheon-caffeine" "${STAGE_PREFIX}/bin/pantheon-caffeine"
    install -Dm644 "${REPO_ROOT}/apps/pantheon-plus-gui/pantheon-plus.desktop" "${STAGE_PREFIX}/share/applications/pantheon-plus.desktop"
    install -Dm755 "${REPO_ROOT}/apps/pantheon-clip/pantheon-clip-daemon"  "${STAGE_PREFIX}/bin/pantheon-clip-daemon"
    install -Dm755 "${REPO_ROOT}/apps/pantheon-clip/pantheon-clip-ui"      "${STAGE_PREFIX}/bin/pantheon-clip-ui"
    install -Dm644 "${REPO_ROOT}/apps/pantheon-clip/pantheon-clip.service" "${STAGE_PREFIX}/lib/systemd/user/pantheon-clip.service"
    install -Dm644 "${REPO_ROOT}/apps/pantheon-launcher/pantheon-launcher.service" "${STAGE_PREFIX}/lib/systemd/user/pantheon-launcher.service"
    install -Dm755 "${REPO_ROOT}/apps/pantheon-snip/pantheon-snip"         "${STAGE_PREFIX}/bin/pantheon-snip"
    install -Dm755 "${REPO_ROOT}/apps/pantheon-snip/pantheon-pin"          "${STAGE_PREFIX}/bin/pantheon-pin"
fi

# ---------------------------------------------------------------------------
# 4. Themes, icons, fontconfig, greeter helpers, Fcitx5 themes
# ---------------------------------------------------------------------------
if want assets theme; then
    echo ""
    echo "==> [assets] Staging icon theme, greeter theme, and Fcitx5 assets..."
    if [[ -d "${REPO_ROOT}/theme/icons/elementary-pantheon-milo" ]]; then
        install -d "${STAGE_PREFIX}/share/icons/elementary-pantheon-milo"
        cp -a "${REPO_ROOT}/theme/icons/elementary-pantheon-milo/." "${STAGE_PREFIX}/share/icons/elementary-pantheon-milo/"
    fi
    install -Dm755 "${REPO_ROOT}/greeter/apply-pantheon-gdm.sh" "${STAGE_PREFIX}/bin/apply-pantheon-gdm"
    install -Dm644 "${REPO_ROOT}/greeter/pantheon-gdm.css"      "${STAGE_PREFIX}/share/pantheon-fork/greeter/pantheon-gdm.css"
    install -Dm755 "${REPO_ROOT}/theme/apply-pantheon-settings.sh" "${STAGE_PREFIX}/share/pantheon-fork/apply-pantheon-settings.sh"
    if [[ -d "${REPO_ROOT}/input/fcitx5-themes" ]]; then
        install -d "${STAGE_PREFIX}/share/fcitx5/themes"
        cp -a "${REPO_ROOT}/input/fcitx5-themes/." "${STAGE_PREFIX}/share/fcitx5/themes/"
    fi
    if [[ -f "${REPO_ROOT}/input/sync-fcitx5-accent.py" ]]; then
        install -Dm755 "${REPO_ROOT}/input/sync-fcitx5-accent.py" "${STAGE_PREFIX}/bin/sync-fcitx5-accent"
    fi
fi

# ---------------------------------------------------------------------------
# 5. Optional Fcitx5 XWayland scale addon
# ---------------------------------------------------------------------------
if [[ "$BUILD_FCITX5" -eq 1 ]] && want fcitx5 ibusxwaylandscale; then
    if pkg-config --exists Fcitx5Core Fcitx5Utils xcb xcb-randr wayland-client 2>/dev/null && command -v wayland-scanner >/dev/null 2>&1; then
        echo ""
        echo "==> [fcitx5] Building ibusxwaylandscale addon..."
        FBUILD="${BUILD_ROOT}/fcitx5-xwayland-scale"
        rm -rf "$FBUILD"
        mkdir -p "$FBUILD"
        wayland-scanner client-header "${REPO_ROOT}/input/fcitx5-xwayland-scale/xdg-output-unstable-v1.xml" "${FBUILD}/xdg-output-unstable-v1-client-protocol.h"
        wayland-scanner private-code  "${REPO_ROOT}/input/fcitx5-xwayland-scale/xdg-output-unstable-v1.xml" "${FBUILD}/xdg-output-unstable-v1-protocol.c"
        FCITX_MOD_CFLAGS="$(pkg-config --cflags Fcitx5Module 2>/dev/null || echo '-I/usr/include/Fcitx5/Module')"
        # shellcheck disable=SC2046
        gcc -O2 -fPIC -c "${FBUILD}/xdg-output-unstable-v1-protocol.c" -o "${FBUILD}/xdg-output-protocol.o" $(pkg-config --cflags wayland-client)
        # shellcheck disable=SC2046,SC2086
        g++ -std=c++20 -O2 -Wall -Wextra -fPIC -shared \
            -I"${FBUILD}" ${FCITX_MOD_CFLAGS} \
            "${REPO_ROOT}/input/fcitx5-xwayland-scale/ibusxwaylandscale.cpp" \
            "${FBUILD}/xdg-output-protocol.o" \
            $(pkg-config --cflags --libs Fcitx5Core Fcitx5Utils xcb xcb-randr wayland-client) \
            -o "${FBUILD}/libibusxwaylandscale.so"
        install -Dm755 "${FBUILD}/libibusxwaylandscale.so" "${DESTDIR_PATH}${FCITX5_ADDON_DIR}/libibusxwaylandscale.so"
        install -Dm644 "${REPO_ROOT}/input/fcitx5-xwayland-scale/ibusxwaylandscale.conf" "${STAGE_PREFIX}/share/fcitx5/addon/ibusxwaylandscale.conf"
    else
        echo "==> [fcitx5] Skipping ibusxwaylandscale (Fcitx5 / wayland-scanner dev deps missing)"
    fi
fi

# Restore clean prefix inside staged .pc files before final packaging/install
for pc in "${STAGE_PREFIX}/${LIBDIR}/pkgconfig/"*.pc; do
    [[ -f "$pc" ]] || continue
    sed -i "s|^prefix=${DESTDIR_PATH}${PREFIX}\$|prefix=${PREFIX}|" "$pc"
done

echo ""
echo "==> Unified build staged cleanly into: ${DESTDIR_PATH}"

if [[ "$INSTALL_MODE" -eq 1 ]]; then
    echo "==> Installing staged root into / ..."
    if [[ "$(id -u)" -eq 0 ]]; then
        cp -a "${DESTDIR_PATH}/." /
    else
        sudo cp -a "${DESTDIR_PATH}/." /
    fi
    echo "==> Installed! Re-login or reboot to start the full pantheon-fork session."
fi
