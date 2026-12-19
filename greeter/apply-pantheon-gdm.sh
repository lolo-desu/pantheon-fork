#!/usr/bin/env bash
# Build and apply pixel-accurate Pantheon 8 (elementary OS 8 Dark) theme onto GDM
# + sync monitors.xml, dconf, wallpaper, icon theme, and fonts for the GDM greeter.
# Distro-agnostic: supports BOTH Arch/CachyOS (gdm, /var/lib/gdm, gnome-shell-theme.gresource)
# and Debian/Ubuntu (Debian-gdm, /var/lib/gdm3, gdm3-theme.gresource / update-alternatives).
# Safe for pacman/apt hook re-runs (extracts from upstream gresource, backs up .orig once).
set -euo pipefail

run_root() {
    if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CSS_OVERLAY="${PANTHEON_GDM_CSS:-$SCRIPT_DIR/pantheon-gdm.css}"
STATE_DIR="/usr/local/share/pantheon-gdm"
ORIG_BACKUP="$STATE_DIR/gnome-shell-theme.gresource.orig"
WALLPAPER_DEST="/usr/share/backgrounds/pantheon-gdm-wallpaper"

detect_target_user() {
    local cand=""
    if [[ -n "${PANTHEON_GDM_USER:-}" ]] && id "$PANTHEON_GDM_USER" >/dev/null 2>&1; then
        printf '%s' "$PANTHEON_GDM_USER"
        return 0
    fi
    if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]] && id "$SUDO_USER" >/dev/null 2>&1; then
        printf '%s' "$SUDO_USER"
        return 0
    fi
    if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
        id -un
        return 0
    fi
    if command -v loginctl >/dev/null 2>&1; then
        local sid uid user stype sclass sstate
        while read -r sid uid user _; do
            [[ -n "$sid" && -n "$user" ]] || continue
            case "$user" in
                root|gdm|Debian-gdm|lightdm|sddm|greeter) continue ;;
            esac
            stype="$(loginctl show-session "$sid" -p Type --value 2>/dev/null || true)"
            sclass="$(loginctl show-session "$sid" -p Class --value 2>/dev/null || true)"
            sstate="$(loginctl show-session "$sid" -p State --value 2>/dev/null || true)"
            if [[ "$sclass" == "user" && ( "$stype" == "wayland" || "$stype" == "x11" ) && ( "$sstate" == "active" || "$sstate" == "online" ) ]]; then
                if id "$user" >/dev/null 2>&1; then
                    printf '%s' "$user"
                    return 0
                fi
            fi
        done < <(loginctl list-sessions --no-legend 2>/dev/null || true)
    fi
    cand="$(awk -F: '$3 >= 1000 && $3 < 65534 && $7 !~ /(nologin|false)$/ {print $1; exit}' /etc/passwd 2>/dev/null || true)"
    if [[ -n "$cand" ]] && id "$cand" >/dev/null 2>&1; then
        printf '%s' "$cand"
        return 0
    fi
    return 0
}

TARGET_USER="$(detect_target_user)"
TARGET_HOME=""
if [[ -n "$TARGET_USER" ]]; then
    TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6 || true)"
fi

# Detect GDM home directory (Arch: /var/lib/gdm, Debian/Ubuntu: /var/lib/gdm3)
if [[ -d /var/lib/gdm3 ]] || getent passwd Debian-gdm >/dev/null 2>&1; then
    GDM_HOME="/var/lib/gdm3"
else
    GDM_HOME="/var/lib/gdm"
fi

# Detect GResource target (Debian/Ubuntu gdm3-theme.gresource alternative vs Arch gnome-shell-theme.gresource)
USE_DEBIAN_ALTERNATIVES=0
CUSTOM_GRESOURCE="$STATE_DIR/pantheon-gdm-theme.gresource"
GRESOURCE_TARGET="/usr/share/gnome-shell/gnome-shell-theme.gresource"

if command -v update-alternatives >/dev/null 2>&1 && update-alternatives --query gdm3-theme.gresource >/dev/null 2>&1; then
    USE_DEBIAN_ALTERNATIVES=1
    GRESOURCE_TARGET="/usr/share/gnome-shell/gdm3-theme.gresource"
elif [[ -L /usr/share/gnome-shell/gdm3-theme.gresource ]]; then
    USE_DEBIAN_ALTERNATIVES=1
    GRESOURCE_TARGET="/usr/share/gnome-shell/gdm3-theme.gresource"
fi

if [[ "$USE_DEBIAN_ALTERNATIVES" -eq 0 && ! -f "$GRESOURCE_TARGET" ]]; then
    echo "ERROR: $GRESOURCE_TARGET not found (gnome-shell installed?)" >&2
    exit 1
fi

if [[ ! -f "$CSS_OVERLAY" ]]; then
    if [[ -f "$STATE_DIR/pantheon-gdm.css" ]]; then
        CSS_OVERLAY="$STATE_DIR/pantheon-gdm.css"
    else
        echo "ERROR: pantheon-gdm.css not found" >&2
        exit 1
    fi
fi

run_root install -d -m 755 "$STATE_DIR"
if [[ "$(realpath "$CSS_OVERLAY")" != "$(realpath -m "$STATE_DIR/pantheon-gdm.css")" ]]; then
    run_root install -Dm644 "$CSS_OVERLAY" "$STATE_DIR/pantheon-gdm.css"
fi

is_gresource_patched() {
    local gr_path="$1"
    [[ -f "$gr_path" ]] || { printf 'no'; return 0; }
    python3 - "$gr_path" <<'PY'
import sys, gi
gi.require_version('Gio', '2.0')
from gi.repository import Gio
try:
    res = Gio.Resource.load(sys.argv[1])
    res.lookup_data('/org/gnome/shell/theme/pantheon-gdm-bg.jpg', Gio.ResourceLookupFlags.NONE)
    print("yes")
except Exception:
    print("no")
PY
}

# Resolve upstream base gresource
BASE_GRESOURCE=""
if [[ "$USE_DEBIAN_ALTERNATIVES" -eq 1 ]]; then
    while IFS= read -r alt; do
        [[ -n "$alt" && -f "$alt" ]] || continue
        if [[ "$(realpath "$alt")" == "$(realpath -m "$CUSTOM_GRESOURCE")" ]]; then
            continue
        fi
        if [[ "$(is_gresource_patched "$alt")" == "no" ]]; then
            BASE_GRESOURCE="$alt"
            break
        fi
    done < <(update-alternatives --list gdm3-theme.gresource 2>/dev/null || true)

    if [[ -z "$BASE_GRESOURCE" ]]; then
        for cand in /usr/share/gnome-shell/gnome-shell-theme.gresource "$ORIG_BACKUP"; do
            if [[ -f "$cand" && "$(is_gresource_patched "$cand")" == "no" ]]; then
                BASE_GRESOURCE="$cand"
                break
            fi
        done
    fi
    if [[ -z "$BASE_GRESOURCE" && -f "$GRESOURCE_TARGET" ]]; then
        BASE_GRESOURCE="$(realpath "$GRESOURCE_TARGET")"
    fi
    if [[ -n "$BASE_GRESOURCE" && "$(is_gresource_patched "$BASE_GRESOURCE")" == "no" ]]; then
        run_root install -Dm644 "$BASE_GRESOURCE" "$ORIG_BACKUP"
    fi
else
    if [[ "$(is_gresource_patched "$GRESOURCE_TARGET")" == "no" ]]; then
        # Fresh upstream gresource (first run or right after pacman/apt upgraded gnome-shell)
        run_root install -Dm644 "$GRESOURCE_TARGET" "$ORIG_BACKUP"
    fi
    if [[ -f "$ORIG_BACKUP" ]]; then
        BASE_GRESOURCE="$ORIG_BACKUP"
    else
        BASE_GRESOURCE="$GRESOURCE_TARGET"
    fi
fi

if [[ -z "$BASE_GRESOURCE" || ! -f "$BASE_GRESOURCE" ]]; then
    echo "ERROR: could not locate upstream GNOME Shell theme gresource" >&2
    exit 1
fi

# Read target user's GSettings/dconf cleanly (works both as user and as root)
read_user_setting() {
    local schema="$1"
    local key="$2"
    local dconf_path="$3"
    local val=""

    if [[ -z "$TARGET_USER" || -z "$TARGET_HOME" ]]; then
        return 0
    fi

    if [[ "${EUID:-$(id -u)}" -ne 0 ]] && [[ "$(id -un)" == "$TARGET_USER" ]]; then
        if command -v dconf >/dev/null 2>&1; then
            val="$(dconf read "$dconf_path" 2>/dev/null || true)"
        fi
        if [[ -z "$val" ]] && command -v gsettings >/dev/null 2>&1; then
            val="$(gsettings get "$schema" "$key" 2>/dev/null || true)"
        fi
    else
        local target_uid
        target_uid="$(id -u "$TARGET_USER" 2>/dev/null || true)"
        if [[ -n "$target_uid" && -S "/run/user/${target_uid}/bus" ]] && command -v runuser >/dev/null 2>&1 && command -v gsettings >/dev/null 2>&1; then
            val="$(runuser -u "$TARGET_USER" -- env \
                HOME="$TARGET_HOME" \
                XDG_CONFIG_HOME="$TARGET_HOME/.config" \
                XDG_RUNTIME_DIR="/run/user/${target_uid}" \
                DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${target_uid}/bus" \
                gsettings get "$schema" "$key" 2>/dev/null || true)"
        fi
        if [[ -z "$val" ]] && command -v dconf >/dev/null 2>&1 && command -v runuser >/dev/null 2>&1; then
            val="$(runuser -u "$TARGET_USER" -- env \
                HOME="$TARGET_HOME" \
                XDG_CONFIG_HOME="$TARGET_HOME/.config" \
                dconf read "$dconf_path" 2>/dev/null || true)"
        fi
    fi

    printf '%s' "$val"
}

unquote_gvariant_str() {
    local raw="$1"
    raw="${raw#"${raw%%[![:space:]]*}"}"
    raw="${raw%"${raw##*[![:space:]]}"}"
    if [[ "$raw" == \'*\' && ${#raw} -ge 2 ]]; then
        raw="${raw:1:${#raw}-2}"
    elif [[ "$raw" == \"*\" && ${#raw} -ge 2 ]]; then
        raw="${raw:1:${#raw}-2}"
    fi
    printf '%s' "$raw"
}

decode_file_uri() {
    python3 - "$1" <<'PY'
import sys, urllib.parse
s = sys.argv[1].strip().strip("'\"")
if s.startswith("file://"):
    print(urllib.parse.unquote(s[7:]))
elif s.startswith("/"):
    print(s)
PY
}

dconf_escape_str() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\'/\\\'}"
    printf "'%s'" "$s"
}

# Resolve target user's desktop preferences dynamically
RAW_COLOR_SCHEME="$(read_user_setting org.gnome.desktop.interface color-scheme /org/gnome/desktop/interface/color-scheme)"
COLOR_SCHEME="$(unquote_gvariant_str "$RAW_COLOR_SCHEME")"
COLOR_SCHEME="${COLOR_SCHEME:-prefer-dark}"

RAW_GTK_THEME="$(read_user_setting org.gnome.desktop.interface gtk-theme /org/gnome/desktop/interface/gtk-theme)"
GTK_THEME="$(unquote_gvariant_str "$RAW_GTK_THEME")"
if [[ -z "$GTK_THEME" ]]; then
    if [[ -d /usr/share/themes/io.elementary.stylesheet.blueberry ]]; then
        GTK_THEME="io.elementary.stylesheet.blueberry"
    else
        GTK_THEME="Adwaita"
    fi
fi

RAW_ACCENT_COLOR="$(read_user_setting org.gnome.desktop.interface accent-color /org/gnome/desktop/interface/accent-color)"
ACCENT_COLOR="$(unquote_gvariant_str "$RAW_ACCENT_COLOR")"

RAW_ICON_THEME="$(read_user_setting org.gnome.desktop.interface icon-theme /org/gnome/desktop/interface/icon-theme)"
ICON_THEME="$(unquote_gvariant_str "$RAW_ICON_THEME")"
ICON_THEME="${ICON_THEME:-elementary}"

RAW_CURSOR_THEME="$(read_user_setting org.gnome.desktop.interface cursor-theme /org/gnome/desktop/interface/cursor-theme)"
CURSOR_THEME="$(unquote_gvariant_str "$RAW_CURSOR_THEME")"
CURSOR_THEME="${CURSOR_THEME:-elementary}"

RAW_CURSOR_SIZE="$(read_user_setting org.gnome.desktop.interface cursor-size /org/gnome/desktop/interface/cursor-size)"
CURSOR_SIZE="$(printf '%s' "$RAW_CURSOR_SIZE" | tr -cd '0-9')"
CURSOR_SIZE="${CURSOR_SIZE:-24}"

RAW_FONT_NAME="$(read_user_setting org.gnome.desktop.interface font-name /org/gnome/desktop/interface/font-name)"
FONT_NAME="$(unquote_gvariant_str "$RAW_FONT_NAME")"
FONT_NAME="${FONT_NAME:-Sans 10}"

RAW_DOC_FONT="$(read_user_setting org.gnome.desktop.interface document-font-name /org/gnome/desktop/interface/document-font-name)"
DOCUMENT_FONT_NAME="$(unquote_gvariant_str "$RAW_DOC_FONT")"
DOCUMENT_FONT_NAME="${DOCUMENT_FONT_NAME:-$FONT_NAME}"

RAW_MONO_FONT="$(read_user_setting org.gnome.desktop.interface monospace-font-name /org/gnome/desktop/interface/monospace-font-name)"
MONOSPACE_FONT_NAME="$(unquote_gvariant_str "$RAW_MONO_FONT")"
MONOSPACE_FONT_NAME="${MONOSPACE_FONT_NAME:-Monospace 10}"

RAW_FONT_HINTING="$(read_user_setting org.gnome.desktop.interface font-hinting /org/gnome/desktop/interface/font-hinting)"
FONT_HINTING="$(unquote_gvariant_str "$RAW_FONT_HINTING")"
FONT_HINTING="${FONT_HINTING:-slight}"

RAW_TEXT_SCALE="$(read_user_setting org.gnome.desktop.interface text-scaling-factor /org/gnome/desktop/interface/text-scaling-factor)"
TEXT_SCALING_FACTOR="$(python3 - "$RAW_TEXT_SCALE" <<'PY'
import sys
try:
    v = float(sys.argv[1].strip())
    if 0.5 <= v <= 3.0:
        print(f"{v:.4g}")
    else:
        print("1.0")
except Exception:
    print("1.0")
PY
)"

RAW_CLOCK_FORMAT="$(read_user_setting org.gnome.desktop.interface clock-format /org/gnome/desktop/interface/clock-format)"
CLOCK_FORMAT="$(unquote_gvariant_str "$RAW_CLOCK_FORMAT")"
if [[ "$CLOCK_FORMAT" != "12h" && "$CLOCK_FORMAT" != "24h" ]]; then
    CLOCK_FORMAT="24h"
fi

# Resolve wallpaper dynamically from target user's picture-uri-dark / picture-uri
RAW_WP_DARK="$(read_user_setting org.gnome.desktop.background picture-uri-dark /org/gnome/desktop/background/picture-uri-dark)"
RAW_WP_LIGHT="$(read_user_setting org.gnome.desktop.background picture-uri /org/gnome/desktop/background/picture-uri)"

USER_WP_PATH=""
for raw_uri in "$RAW_WP_DARK" "$RAW_WP_LIGHT"; do
    [[ -n "$raw_uri" ]] || continue
    dec="$(decode_file_uri "$raw_uri")"
    if [[ -n "$dec" && -f "$dec" ]]; then
        USER_WP_PATH="$dec"
        break
    fi
done

WALLPAPER_SRC=""
if [[ -n "$USER_WP_PATH" ]]; then
    run_root install -Dm644 "$USER_WP_PATH" "$WALLPAPER_DEST"
    WALLPAPER_SRC="$WALLPAPER_DEST"
elif [[ -f "$WALLPAPER_DEST" ]]; then
    WALLPAPER_SRC="$WALLPAPER_DEST"
else
    for fallback_wp in \
        /usr/share/backgrounds/elementaryos-default \
        /usr/share/backgrounds/odin-dark.jpg \
        /usr/share/backgrounds/default.jpg \
        /usr/share/backgrounds/default.png; do
        if [[ -f "$fallback_wp" ]]; then
            WALLPAPER_SRC="$fallback_wp"
            break
        fi
    done
    if [[ -z "$WALLPAPER_SRC" && -d /usr/share/backgrounds ]]; then
        WALLPAPER_SRC="$(find /usr/share/backgrounds -maxdepth 2 -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) | sort | head -n1 || true)"
    fi
fi

MONITORS_XML=""
if [[ -n "$TARGET_HOME" && -f "$TARGET_HOME/.config/monitors.xml" ]]; then
    MONITORS_XML="$TARGET_HOME/.config/monitors.xml"
elif [[ -f /etc/xdg/monitors.xml ]]; then
    MONITORS_XML="/etc/xdg/monitors.xml"
fi

echo "==> Pantheon GDM theme target user: ${TARGET_USER:-system-default}"
echo "==> GDM home: ${GDM_HOME} | target gresource: ${GRESOURCE_TARGET} (alternatives=${USE_DEBIAN_ALTERNATIVES})"
echo "==> Syncing settings: gtk-theme=${GTK_THEME}, accent=${ACCENT_COLOR:-auto}, icon=${ICON_THEME}, cursor=${CURSOR_THEME}, font='${FONT_NAME}', mono='${MONOSPACE_FONT_NAME}', scale=${TEXT_SCALING_FACTOR}, clock=${CLOCK_FORMAT}"

WORKDIR="$(mktemp -d /tmp/pantheon-gdm-build.XXXXXX)"
trap 'rm -rf "$WORKDIR"' EXIT

# 1. Extract all entries from stock gresource & render frosted/vignetted backdrop
#    preserving source image aspect ratio (capped cleanly to max 2560px long edge
#    or primary monitor resolution if detectable).
python3 - "$BASE_GRESOURCE" "$WORKDIR" "${WALLPAPER_SRC:-}" "$STATE_DIR/pantheon-gdm.css" "${MONITORS_XML:-}" "${GTK_THEME:-}" "${ACCENT_COLOR:-}" <<'PY'
import os, re, sys, xml.etree.ElementTree as ET
import gi
gi.require_version('Gio', '2.0')
from gi.repository import Gio
from PIL import Image, ImageFilter, ImageEnhance, ImageDraw, ImageOps

base_gr, workdir, wp_src, overlay_css_path, monitors_xml, gtk_theme, gnome_accent = sys.argv[1:8]

ELEMENTARY_ACCENTS = {
    "banana":     (0xfff394, 0xffe16b, 0xf9c440, 0xd48e15, 0xad5f00),
    "blueberry":  (0x8cd5ff, 0x64baff, 0x3689e6, 0x0d52bf, 0x002e99),
    "bubblegum":  (0xfe9ab8, 0xf4679d, 0xde3e80, 0xbc245d, 0x910e38),
    "cocoa":      (0xa3907c, 0x8a715e, 0x715344, 0x57392d, 0x3d211b),
    "grape":      (0xe4c6fa, 0xcd9ef7, 0xa56de2, 0x7239b3, 0x452981),
    "latte":      (0xefdfc4, 0xe7c591, 0xcfa25e, 0xb6802e, 0x804b00),
    "lime":       (0xd1ff82, 0x9bdb4d, 0x68b723, 0x3a9104, 0x206b00),
    "mint":       (0x89ffdd, 0x43d6b5, 0x28bca3, 0x0e9a83, 0x007367),
    "orange":     (0xffc27d, 0xffa154, 0xf37329, 0xcc3b02, 0xa62100),
    "slate":      (0x95a3ab, 0x667885, 0x485a6c, 0x273445, 0x0e141f),
    "strawberry": (0xff8c82, 0xed5353, 0xc6262e, 0xa10705, 0x7a0000),
}
GNOME_ACCENT_MAP = {
    "blue": "blueberry", "teal": "mint", "green": "lime", "yellow": "banana",
    "orange": "orange", "red": "strawberry", "pink": "bubblegum", "purple": "grape",
    "slate": "slate",
}

def resolve_accent_flavor(theme, accent):
    prefix = "io.elementary.stylesheet."
    if theme.startswith(prefix):
        fl = theme[len(prefix):].strip().lower()
        if fl in ELEMENTARY_ACCENTS:
            return fl
    return GNOME_ACCENT_MAP.get((accent or "").strip().lower(), "blueberry")

def mix_hex(a, b, t):
    ar, ag, ab = (a >> 16) & 255, (a >> 8) & 255, a & 255
    br, bg, bb = (b >> 16) & 255, (b >> 8) & 255, b & 255
    return (
        (max(0, min(255, int(round(ar + (br - ar) * t)))) << 16)
        | (max(0, min(255, int(round(ag + (bg - ag) * t)))) << 8)
        | max(0, min(255, int(round(ab + (bb - ab) * t))))
    )

def apply_accent_to_css(css_text, flavor):
    if flavor == "blueberry":
        return css_text
    _a100, a300, a500, a700, _a900 = ELEMENTARY_ACCENTS[flavor]
    hover = mix_hex(a500, a300, 0.25)
    active = mix_hex(a500, a700, 0.28)
    r5, g5, b5 = (a500 >> 16) & 255, (a500 >> 8) & 255, a500 & 255
    repls = {
        "#3689e6": f"#{a500:06x}",
        "#64baff": f"#{a300:06x}",
        "#4a98f0": f"#{hover:06x}",
        "#2874cc": f"#{active:06x}",
        "54, 137, 230": f"{r5}, {g5}, {b5}",
    }
    for old, new in repls.items():
        css_text = re.sub(re.escape(old), new, css_text, flags=re.IGNORECASE)
    return css_text

accent_flavor = resolve_accent_flavor(gtk_theme, gnome_accent)
theme_dir = os.path.join(workdir, "theme")
os.makedirs(theme_dir, exist_ok=True)

res = Gio.Resource.load(base_gr)
entries = []

def extract(prefix):
    for child in res.enumerate_children(prefix, Gio.ResourceLookupFlags.NONE):
        full = prefix + child
        if child.endswith('/'):
            extract(full)
        else:
            rel = full.removeprefix('/org/gnome/shell/theme/')
            if rel == 'pantheon-gdm-bg.jpg':
                continue
            out_path = os.path.join(theme_dir, rel)
            os.makedirs(os.path.dirname(out_path), exist_ok=True)
            data = res.lookup_data(full, Gio.ResourceLookupFlags.NONE).get_data()
            with open(out_path, 'wb') as f:
                f.write(data)
            entries.append(rel)

extract('/org/gnome/shell/theme/')

def detect_primary_monitor_max_edge(xml_path):
    if not xml_path or not os.path.isfile(xml_path):
        return None
    try:
        root = ET.parse(xml_path).getroot()
        first_mode = None
        for lm in root.findall('.//logicalmonitor'):
            is_primary = (lm.findtext('primary', '').strip().lower() == 'yes')
            mode = lm.find('.//monitor/mode')
            if mode is None:
                continue
            w = int(mode.findtext('width', '0'))
            h = int(mode.findtext('height', '0'))
            if w > 0 and h > 0:
                if first_mode is None:
                    first_mode = (w, h)
                if is_primary:
                    return max(w, h)
        if first_mode is not None:
            return max(first_mode)
    except Exception:
        pass
    return None

mon_edge = detect_primary_monitor_max_edge(monitors_xml)
max_edge = 2560
if mon_edge is not None:
    max_edge = max(1280, min(2560, mon_edge))

if wp_src and os.path.isfile(wp_src):
    img = Image.open(wp_src)
    img = ImageOps.exif_transpose(img).convert('RGB')
    sw, sh = img.size
    long_edge = max(sw, sh)
    if long_edge > max_edge:
        scale = max_edge / float(long_edge)
        tw = max(1, int(round(sw * scale)))
        th = max(1, int(round(sh * scale)))
        img = img.resize((tw, th), Image.Resampling.LANCZOS)
    else:
        tw, th = sw, sh
else:
    # Graceful fallback gradient if no wallpaper file exists on host
    tw, th = 1920, 1080
    img = Image.new('RGB', (tw, th), (24, 28, 36))
    draw_bg = ImageDraw.Draw(img)
    for y in range(th):
        t = y / float(max(1, th - 1))
        r = int(round(28 - 10 * t))
        g = int(round(34 - 12 * t))
        b = int(round(46 - 16 * t))
        draw_bg.line([(0, y), (tw, y)], fill=(r, g, b))

# Subtle elementary OS 8 greeter blur + calm atmospheric darken (scaled to image size)
blur_radius = max(4.0, round(9.0 * max(tw, th) / 2560.0, 2))
img = img.filter(ImageFilter.GaussianBlur(radius=blur_radius))
img = ImageEnhance.Brightness(img).enhance(0.82)
img = ImageEnhance.Contrast(img).enhance(1.04)

# Soft top panel scrim for crisp white text/card pop (proportional to image height)
scrim_h = max(64, min(th, int(round(th * 110.0 / 1440.0))))
overlay = Image.new('RGBA', (tw, th), (0, 0, 0, 0))
draw = ImageDraw.Draw(overlay)
for y in range(scrim_h):
    alpha = int(round(78 * ((1.0 - y / float(scrim_h)) ** 1.7)))
    draw.line([(0, y), (tw, y)], fill=(12, 14, 18, alpha))
img = Image.alpha_composite(img.convert('RGBA'), overlay).convert('RGB')

bg_out = os.path.join(theme_dir, 'pantheon-gdm-bg.jpg')
img.save(bg_out, 'JPEG', quality=92, optimize=True)
entries.append('pantheon-gdm-bg.jpg')

# Append Pantheon 8 CSS overlay to dark & light stylesheets (preserve upstream intact)
with open(overlay_css_path, 'r', encoding='utf-8') as f:
    overlay_css = "\n\n" + apply_accent_to_css(f.read(), accent_flavor)

for css_name in ('gnome-shell-dark.css', 'gnome-shell-light.css', 'gnome-shell.css'):
    p = os.path.join(theme_dir, css_name)
    if os.path.isfile(p):
        with open(p, 'a', encoding='utf-8') as f:
            f.write(overlay_css)

# Generate GResource XML manifest
root = ET.Element('gresources')
gr = ET.SubElement(root, 'gresource', prefix='/org/gnome/shell/theme')
for rel in sorted(set(entries)):
    f_el = ET.SubElement(gr, 'file')
    f_el.text = rel
tree = ET.ElementTree(root)
ET.indent(tree, space="  ")
tree.write(os.path.join(theme_dir, 'gnome-shell-theme.gresource.xml'), encoding='utf-8', xml_declaration=True)
print(f"Prepared {len(set(entries))} gresource entries (accent={accent_flavor}, backdrop {tw}x{th} from {wp_src or 'generated-fallback'})")
PY

# 2. Compile & atomically install gnome-shell / gdm3 theme gresource
glib-compile-resources \
    --sourcedir="$WORKDIR/theme" \
    --target="$WORKDIR/gnome-shell-theme.gresource" \
    "$WORKDIR/theme/gnome-shell-theme.gresource.xml"

if [[ "$USE_DEBIAN_ALTERNATIVES" -eq 1 ]]; then
    run_root install -Dm644 "$WORKDIR/gnome-shell-theme.gresource" "${CUSTOM_GRESOURCE}.new"
    run_root mv -f "${CUSTOM_GRESOURCE}.new" "$CUSTOM_GRESOURCE"
    run_root update-alternatives --install \
        /usr/share/gnome-shell/gdm3-theme.gresource \
        gdm3-theme.gresource \
        "$CUSTOM_GRESOURCE" 90
    run_root update-alternatives --set gdm3-theme.gresource "$CUSTOM_GRESOURCE"
else
    run_root install -Dm644 "$WORKDIR/gnome-shell-theme.gresource" "${GRESOURCE_TARGET}.new"
    run_root mv -f "${GRESOURCE_TARGET}.new" "$GRESOURCE_TARGET"
fi

# 3. Mirror active user icon theme to /usr/share/icons/ if installed only in user home so GDM can read it
if [[ -n "$TARGET_HOME" && -n "$ICON_THEME" && "$ICON_THEME" != */* && -d "$TARGET_HOME/.local/share/icons/$ICON_THEME" ]]; then
    run_root rm -rf "/usr/share/icons/$ICON_THEME"
    run_root cp -a "$TARGET_HOME/.local/share/icons/$ICON_THEME" "/usr/share/icons/$ICON_THEME"
    run_root chown -R root:root "/usr/share/icons/$ICON_THEME"
    run_root chmod -R a+rX "/usr/share/icons/$ICON_THEME"
    run_root gtk-update-icon-cache -f "/usr/share/icons/$ICON_THEME" >/dev/null 2>&1 || true
fi

# 4. Sync GDM dconf database (/etc/dconf/profile/gdm + /etc/dconf/db/gdm.d/00-pantheon-gdm)
run_root install -d -m 755 /etc/dconf/profile /etc/dconf/db/gdm.d
{
    printf 'user-db:user\n'
    printf 'system-db:gdm\n'
    if [[ -f /usr/share/gdm/greeter-dconf-defaults ]]; then
        printf 'file-db:/usr/share/gdm/greeter-dconf-defaults\n'
    fi
} | run_root tee /etc/dconf/profile/gdm >/dev/null

WP_URI=""
if [[ -n "$WALLPAPER_SRC" ]]; then
    WP_URI="file://${WALLPAPER_SRC}"
fi

run_root rm -f /etc/dconf/db/gdm.d/00-display
{
    cat <<EOF
[org/gnome/desktop/a11y/applications]
screen-magnifier-enabled=false
screen-keyboard-enabled=false
screen-reader-enabled=false

[org/gnome/desktop/interface]
color-scheme=$(dconf_escape_str "$COLOR_SCHEME")
accent-color='blue'
gtk-theme=$(dconf_escape_str "$GTK_THEME")
icon-theme=$(dconf_escape_str "$ICON_THEME")
cursor-theme=$(dconf_escape_str "$CURSOR_THEME")
cursor-size=${CURSOR_SIZE}
font-name=$(dconf_escape_str "$FONT_NAME")
document-font-name=$(dconf_escape_str "$DOCUMENT_FONT_NAME")
monospace-font-name=$(dconf_escape_str "$MONOSPACE_FONT_NAME")
font-hinting=$(dconf_escape_str "$FONT_HINTING")
scaling-factor=uint32 0
text-scaling-factor=${TEXT_SCALING_FACTOR}
clock-format=$(dconf_escape_str "$CLOCK_FORMAT")
clock-show-date=true
clock-show-weekday=true
enable-animations=true

[org/gnome/desktop/peripherals/keyboard]
numlock-state=true
EOF
    if [[ -n "$WP_URI" ]]; then
        cat <<EOF

[org/gnome/desktop/background]
picture-uri=$(dconf_escape_str "$WP_URI")
picture-uri-dark=$(dconf_escape_str "$WP_URI")
picture-options='zoom'
EOF
    fi
    cat <<'EOF'

[org/gnome/login-screen]
logo=''
banner-message-enable=false
disable-user-list=false
EOF
} | run_root tee /etc/dconf/db/gdm.d/00-pantheon-gdm >/dev/null
run_root dconf update

# 5. Sync current monitors.xml into GDM home & /etc/xdg/monitors.xml
# (0755/0644 root:root ensures clean readability for both static gdm/Debian-gdm and GDM 51 dynamic UIDs)
if [[ -n "$TARGET_HOME" && -f "$TARGET_HOME/.config/monitors.xml" ]]; then
    run_root install -d -m 755 "${GDM_HOME}/.config"
    run_root install -Dm644 "$TARGET_HOME/.config/monitors.xml" "${GDM_HOME}/.config/monitors.xml"
    run_root install -Dm644 "$TARGET_HOME/.config/monitors.xml" /etc/xdg/monitors.xml
fi

echo "Pantheon 8 GDM theme compiled, installed, and synced cleanly."
