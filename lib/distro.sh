#!/usr/bin/env bash
# Distro & ABI abstraction layer for pantheon-plus (Arch/CachyOS & Debian/Ubuntu)
# Source this file from build and install scripts:
#   source "${REPO_ROOT}/lib/distro.sh"

# Guard against duplicate sourcing
if [[ "${_PANTHEON_PLUS_DISTRO_SH_LOADED:-0}" -eq 1 ]]; then
    return 0
fi
_PANTHEON_PLUS_DISTRO_SH_LOADED=1

detect_distro() {
    DISTRO_ID="unknown"
    DISTRO_ID_LIKE=""
    DISTRO_PRETTY="Unknown Linux"
    DISTRO_FAMILY="unknown"
    PKG_MANAGER="unknown"

    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        source /etc/os-release
        DISTRO_ID="${ID:-unknown}"
        DISTRO_ID_LIKE="${ID_LIKE:-}"
        DISTRO_PRETTY="${PRETTY_NAME:-$DISTRO_ID}"
    fi

    case " ${DISTRO_ID} ${DISTRO_ID_LIKE} " in
        *" debian "*|*" ubuntu "*|*" elementary "*)
            DISTRO_FAMILY="debian"
            PKG_MANAGER="apt"
            ;;
        *" arch "*|*" cachyos "*|*" endeavouros "*|*" manjaro "*)
            DISTRO_FAMILY="arch"
            PKG_MANAGER="pacman"
            ;;
        *)
            if command -v apt-get >/dev/null 2>&1; then
                DISTRO_FAMILY="debian"
                PKG_MANAGER="apt"
            elif command -v pacman >/dev/null 2>&1; then
                DISTRO_FAMILY="arch"
                PKG_MANAGER="pacman"
            fi
            ;;
    esac

    # Multiarch libdir detection
    MULTIARCH_TRIPLE=""
    if command -v dpkg-architecture >/dev/null 2>&1; then
        MULTIARCH_TRIPLE="$(dpkg-architecture -qDEB_HOST_MULTIARCH 2>/dev/null || true)"
    fi
    if [[ -n "$MULTIARCH_TRIPLE" && -d "/usr/lib/${MULTIARCH_TRIPLE}" ]]; then
        MULTIARCH_LIBDIR="/usr/lib/${MULTIARCH_TRIPLE}"
        MESON_LIBDIR="lib/${MULTIARCH_TRIPLE}"
    else
        MULTIARCH_LIBDIR="/usr/lib"
        MESON_LIBDIR="lib"
    fi

    # Wingpanel pkg-config & indicatorsdir detection
    WINGPANEL_PC="wingpanel-9"
    WINGPANEL_INDICATORS_DIR=""
    if command -v pkg-config >/dev/null 2>&1; then
        for pc in wingpanel-9 wingpanel; do
            if pkg-config --exists "$pc" 2>/dev/null; then
                WINGPANEL_PC="$pc"
                WINGPANEL_INDICATORS_DIR="$(pkg-config --variable=indicatorsdir "$pc" 2>/dev/null || true)"
                break
            fi
        done
    fi
    if [[ -z "$WINGPANEL_INDICATORS_DIR" ]]; then
        if [[ -d /usr/lib/wingpanel-9 ]]; then
            WINGPANEL_INDICATORS_DIR="/usr/lib/wingpanel-9"
        elif [[ -d "${MULTIARCH_LIBDIR}/wingpanel-9" ]]; then
            WINGPANEL_INDICATORS_DIR="${MULTIARCH_LIBDIR}/wingpanel-9"
        elif [[ -d "${MULTIARCH_LIBDIR}/wingpanel" ]]; then
            WINGPANEL_INDICATORS_DIR="${MULTIARCH_LIBDIR}/wingpanel"
        else
            WINGPANEL_INDICATORS_DIR="${MULTIARCH_LIBDIR}/wingpanel-9"
        fi
    fi

    # Mutter API & private libdir detection
    MUTTER_PC=""
    MUTTER_API=""
    MUTTER_LIBDIR=""
    if command -v pkg-config >/dev/null 2>&1; then
        MUTTER_PC="$(pkg-config --list-all 2>/dev/null | grep -oE 'libmutter-[0-9]+' | sort -t- -k2 -nr | head -n1 || true)"
        if [[ -n "$MUTTER_PC" ]]; then
            MUTTER_API="${MUTTER_PC#libmutter-}"
            MUTTER_LIBDIR="$(pkg-config --variable=typelibdir "$MUTTER_PC" 2>/dev/null || true)"
            if [[ -z "$MUTTER_LIBDIR" ]]; then
                MUTTER_LIBDIR="$(pkg-config --variable=pkglibdir "$MUTTER_PC" 2>/dev/null || true)"
            fi
            if [[ -z "$MUTTER_LIBDIR" ]]; then
                MUTTER_LIBDIR="${MULTIARCH_LIBDIR}/mutter-${MUTTER_API}"
            fi
        fi
    fi

    # Gala libdir & plugins dir
    GALA_LIBDIR="${MULTIARCH_LIBDIR}"
    if command -v pkg-config >/dev/null 2>&1 && pkg-config --exists gala 2>/dev/null; then
        local pc_gala_libdir
        pc_gala_libdir="$(pkg-config --variable=libdir gala 2>/dev/null || true)"
        if [[ -n "$pc_gala_libdir" ]]; then
            GALA_LIBDIR="$pc_gala_libdir"
        fi
    fi
    GALA_PLUGINS_DIR="${GALA_LIBDIR}/gala/plugins"
    LOCAL_GALA_PLUGINS_DIR="/usr/local/lib/gala/plugins"

    # Fcitx5 addon dir detection
    FCITX5_ADDON_DIR=""
    if command -v pkg-config >/dev/null 2>&1 && pkg-config --exists Fcitx5Core 2>/dev/null; then
        FCITX5_ADDON_DIR="$(pkg-config --variable=addondir Fcitx5Core 2>/dev/null || true)"
        if [[ -z "$FCITX5_ADDON_DIR" ]]; then
            local fcitx_libdir
            fcitx_libdir="$(pkg-config --variable=libdir Fcitx5Core 2>/dev/null || true)"
            if [[ -n "$fcitx_libdir" ]]; then
                FCITX5_ADDON_DIR="${fcitx_libdir}/fcitx5"
            fi
        fi
    fi
    if [[ -z "$FCITX5_ADDON_DIR" ]]; then
        FCITX5_ADDON_DIR="${MULTIARCH_LIBDIR}/fcitx5"
    fi

    export DISTRO_ID DISTRO_ID_LIKE DISTRO_PRETTY DISTRO_FAMILY PKG_MANAGER
    export MULTIARCH_TRIPLE MULTIARCH_LIBDIR MESON_LIBDIR
    export WINGPANEL_PC WINGPANEL_INDICATORS_DIR
    export MUTTER_PC MUTTER_API MUTTER_LIBDIR
    export GALA_LIBDIR GALA_PLUGINS_DIR LOCAL_GALA_PLUGINS_DIR
    export FCITX5_ADDON_DIR
}

# Detect installed upstream version of a package across Arch (pacman) and Debian (dpkg-query).
# Usage: detect_installed_pkg_version <arch_pkg> <debian_pkg1> [debian_pkg2 ...]
detect_installed_pkg_version() {
    local arch_pkg="$1"
    shift
    local ver=""

    if [[ "$DISTRO_FAMILY" == "arch" ]] && command -v pacman >/dev/null 2>&1; then
        ver="$(pacman -Q "$arch_pkg" 2>/dev/null | awk '{print $2}' | sed -E 's/^[0-9]+://; s/-.*$//' || true)"
    elif [[ "$DISTRO_FAMILY" == "debian" ]] && command -v dpkg-query >/dev/null 2>&1; then
        local deb_pkg
        for deb_pkg in "$@"; do
            ver="$(dpkg-query -W -f='${Version}\n' "$deb_pkg" 2>/dev/null | sed -E 's/^[0-9]+://; s/[-+~].*$//' || true)"
            if [[ -n "$ver" ]]; then
                break
            fi
        done
    fi

    printf '%s' "$ver"
}

# Return 0 if installed Mutter API is >= 51 (Arch/CachyOS rolling Mutter 51+), else 1.
is_mutter_51_plus() {
    [[ -n "${MUTTER_API:-}" && "${MUTTER_API}" =~ ^[0-9]+$ && "${MUTTER_API}" -ge 51 ]]
}

# Check required CLI build tools and print distro-specific hints if any are missing.
require_build_tools() {
    local missing=()
    local cmd
    for cmd in "$@"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi
    done

    if (( ${#missing[@]} > 0 )); then
        echo "Error: missing required tool(s): ${missing[*]}" >&2
        if [[ "$DISTRO_FAMILY" == "debian" ]]; then
            echo "On Debian/Ubuntu: sudo apt update && sudo apt install -y git meson ninja-build valac build-essential pkg-config python3 patch" >&2
        elif [[ "$DISTRO_FAMILY" == "arch" ]]; then
            echo "On Arch/CachyOS:  sudo pacman -S --needed git meson ninja vala base-devel pkgconf python patch" >&2
        fi
        return 1
    fi
}

print_distro_summary() {
    echo "Distro:                 ${DISTRO_PRETTY} (family=${DISTRO_FAMILY}, pkg=${PKG_MANAGER})"
    echo "Multiarch libdir:       ${MULTIARCH_LIBDIR} (meson libdir=${MESON_LIBDIR})"
    echo "Mutter API:             ${MUTTER_PC:-not-detected} (libdir=${MUTTER_LIBDIR:-n/a})"
    echo "Gala plugins dir:       ${GALA_PLUGINS_DIR} (local=${LOCAL_GALA_PLUGINS_DIR})"
    echo "Wingpanel indicators:   ${WINGPANEL_INDICATORS_DIR} (pc=${WINGPANEL_PC})"
    echo "Fcitx5 addon dir:       ${FCITX5_ADDON_DIR}"
}

detect_distro
