#!/usr/bin/env python3
"""Regenerate Fcitx5 elementary-pantheon{,-dark} accent colors from Pantheon settings.

Reads org.gnome.desktop.interface (gtk-theme / accent-color) unless --flavor is passed,
and updates highlight.svg, radio.svg, and theme.conf in ~/.local/share/fcitx5/themes/
(or a custom --target-dir) from the canonical template in this directory.
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys

ELEMENTARY_ACCENTS = {
    "banana":     (0xFFF394, 0xFFE16B, 0xF9C440, 0xD48E15, 0xAD5F00),
    "blueberry":  (0x8CD5FF, 0x64BAFF, 0x3689E6, 0x0D52BF, 0x002E99),
    "bubblegum":  (0xFE9AB8, 0xF4679D, 0xDE3E80, 0xBC245D, 0x910E38),
    "cocoa":      (0xA3907C, 0x8A715E, 0x715344, 0x57392D, 0x3D211B),
    "grape":      (0xE4C6FA, 0xCD9EF7, 0xA56DE2, 0x7239B3, 0x452981),
    "latte":      (0xEFDFC4, 0xE7C591, 0xCFA25E, 0xB6802E, 0x804B00),
    "lime":       (0xD1FF82, 0x9BDB4D, 0x68B723, 0x3A9104, 0x206B00),
    "mint":       (0x89FFDD, 0x43D6B5, 0x28BCA3, 0x0E9A83, 0x007367),
    "orange":     (0xFFC27D, 0xFFA154, 0xF37329, 0xCC3B02, 0xA62100),
    "slate":      (0x95A3AB, 0x667885, 0x485A6C, 0x273445, 0x0E141F),
    "strawberry": (0xFF8C82, 0xED5353, 0xC6262E, 0xA10705, 0x7A0000),
}
GNOME_ACCENT_MAP = {
    "blue": "blueberry",
    "teal": "mint",
    "green": "lime",
    "yellow": "banana",
    "orange": "orange",
    "red": "strawberry",
    "pink": "bubblegum",
    "purple": "grape",
    "slate": "slate",
}


def mix_hex(a: int, b: int, t: float) -> int:
    ar, ag, ab = (a >> 16) & 255, (a >> 8) & 255, a & 255
    br, bg, bb = (b >> 16) & 255, (b >> 8) & 255, b & 255
    return (
        (max(0, min(255, int(round(ar + (br - ar) * t)))) << 16)
        | (max(0, min(255, int(round(ag + (bg - ag) * t)))) << 8)
        | max(0, min(255, int(round(ab + (bb - ab) * t))))
    )


def rel_luminance(hx: int) -> float:
    ch = []
    for v in (((hx >> 16) & 255) / 255.0, ((hx >> 8) & 255) / 255.0, (hx & 255) / 255.0):
        ch.append(v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4)
    return 0.2126 * ch[0] + 0.7152 * ch[1] + 0.0722 * ch[2]


def gsettings_get(key: str) -> str:
    try:
        out = subprocess.check_output(
            ["gsettings", "get", "org.gnome.desktop.interface", key],
            text=True,
            stderr=subprocess.DEVNULL,
        ).strip()
        return out.strip("'\"")
    except Exception:
        return ""


def detect_flavor() -> str:
    gtk_theme = gsettings_get("gtk-theme")
    prefix = "io.elementary.stylesheet."
    if gtk_theme.startswith(prefix):
        fl = gtk_theme[len(prefix):].strip().lower()
        if fl in ELEMENTARY_ACCENTS:
            return fl
    accent = gsettings_get("accent-color").strip().lower()
    return GNOME_ACCENT_MAP.get(accent, "blueberry")


def apply_repls(text: str, repls: dict[str, str]) -> str:
    for old, new in repls.items():
        text = re.sub(re.escape(old), new, text, flags=re.IGNORECASE)
    return text


def sync_theme(src_dir: str, dst_dir: str, dark: bool, flavor: str) -> None:
    a100, a300, a500, a700, a900 = ELEMENTARY_ACCENTS[flavor]
    is_light_fill = rel_luminance(a500) > 0.48
    pill_top = mix_hex(a500, a300, 0.38 if dark else 0.62)
    pill_bdr = a900 if dark else a700
    preedit = a300 if dark else a700
    sel_fg = 0x332100 if is_light_fill else 0xFFFFFF
    sel_lbl = mix_hex(sel_fg, a900 if is_light_fill else a100, 0.35)

    os.makedirs(dst_dir, exist_ok=True)
    for fn in sorted(os.listdir(src_dir)):
        sp = os.path.join(src_dir, fn)
        dp = os.path.join(dst_dir, fn)
        if not os.path.isfile(sp):
            continue
        with open(sp, "r", encoding="utf-8") as f:
            content = f.read()
        if fn == "theme.conf":
            content = apply_repls(content, {
                "HighlightCandidateColor=#ffffff": f"HighlightCandidateColor=#{sel_fg:06x}",
                f"HighlightColor={'#64baff' if dark else '#0d52bf'}": f"HighlightColor=#{preedit:06x}",
                "#d6ebff": f"#{sel_lbl:06x}",
                "Blueberry": flavor.capitalize(),
            })
        elif fn == "highlight.svg":
            content = apply_repls(content, {
                ("#4998ee" if dark else "#52a3f6"): f"#{pill_top:06x}",
                "#3689e6": f"#{a500:06x}",
                ("#002e99" if dark else "#0d52bf"): f"#{pill_bdr:06x}",
            })
        elif fn == "radio.svg":
            content = apply_repls(content, {
                "#3689e6": f"#{a500:06x}",
            })
        with open(dp, "w", encoding="utf-8") as f:
            f.write(content)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--flavor", choices=sorted(ELEMENTARY_ACCENTS.keys()), default=None)
    parser.add_argument(
        "--target-dir",
        default=os.path.expanduser("~/.local/share/fcitx5/themes"),
    )
    args = parser.parse_args()

    flavor = args.flavor or detect_flavor()
    repo_themes = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fcitx5-themes")
    for name, is_dark in (("elementary-pantheon", False), ("elementary-pantheon-dark", True)):
        sync_theme(
            os.path.join(repo_themes, name),
            os.path.join(args.target_dir, name),
            is_dark,
            flavor,
        )
    print(f"Synced Fcitx5 elementary-pantheon themes to accent={flavor} ({args.target_dir})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
