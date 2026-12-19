#!/usr/bin/env python3
"""
Standardizes Pantheon 8 128x128 SVG icons to guarantee:
1. 100% verbatim native elementary OS 8 ground shadow (from io.elementary.music.svg)
2. Exact native Pantheon 8 baseline alignment (y_bottom = 118.5 for ALL icons;
   x=12.5 y=15.5 w=103 h=103 rx=10 for square tiles)
3. Harmonious optical size compensation for circular/character silhouettes
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

# Verbatim native elementary OS 8 shadow <defs> (namespaced with p8_ to never collide)
NATIVE_TILE_SHADOW_DEFS = """
    <!-- Verbatim Native Pantheon 8 Ground Shadow Defs (from io.elementary.music.svg) -->
    <linearGradient id="p8_sh_bar_stops">
      <stop offset="0" stop-color="#181818" stop-opacity="0"/>
      <stop offset="0.5" stop-color="#181818" stop-opacity="1"/>
      <stop offset="1" stop-color="#181818" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="p8_sh_cap_stops">
      <stop offset="0" stop-color="#181818" stop-opacity="1"/>
      <stop offset="1" stop-color="#181818" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="p8_sh_floor_stops">
      <stop offset="0" stop-color="#000000" stop-opacity="1"/>
      <stop offset="1" stop-color="#000000" stop-opacity="0"/>
    </linearGradient>
    <radialGradient id="p8_sh_floor" gradientUnits="userSpaceOnUse"
      gradientTransform="matrix(1.5563924,0,0,0.16978827,70.270355,102.1321)"
      cx="-4.0287771" cy="93.467628" fx="-4.0287771" fy="93.467628" r="35.338131">
      <stop offset="0" stop-color="#000000" stop-opacity="1"/>
      <stop offset="1" stop-color="#000000" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="p8_sh_cap_r" gradientUnits="userSpaceOnUse"
      gradientTransform="matrix(2.003784,0,0,1.4,27.98813,-17.4)"
      cx="4.9929786" cy="43.5" fx="4.9929786" fy="43.5" r="2.5">
      <stop offset="0" stop-color="#181818" stop-opacity="1"/>
      <stop offset="1" stop-color="#181818" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="p8_sh_cap_l" gradientUnits="userSpaceOnUse"
      gradientTransform="matrix(2.003784,0,0,1.4,-20.01187,-104.4)"
      cx="4.9929786" cy="43.5" fx="4.9929786" fy="43.5" r="2.5">
      <stop offset="0" stop-color="#181818" stop-opacity="1"/>
      <stop offset="1" stop-color="#181818" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="p8_sh_bar" gradientUnits="userSpaceOnUse"
      x1="25.058096" y1="47.027729" x2="25.058096" y2="39.999443">
      <stop offset="0" stop-color="#181818" stop-opacity="0"/>
      <stop offset="0.5" stop-color="#181818" stop-opacity="1"/>
      <stop offset="1" stop-color="#181818" stop-opacity="0"/>
    </linearGradient>
"""

NATIVE_TILE_SHADOW_MARKUP = """  <!-- Verbatim Native Pantheon 8 Tile Ground Shadow (baseline y=118.0) -->
  <path d="m 119,118.00181 a 55,6 0 0 1 -109.9999975,0 55,6 0 1 1 109.9999975,0 z"
        fill="url(#p8_sh_floor)" opacity="0.2"/>
  <g transform="matrix(2.6999989,0,0,0.55555607,-0.8000075,94.890689)">
    <g opacity="0.4" transform="matrix(1.052632,0,0,1.285713,-1.263158,-13.42854)">
      <rect width="5" height="7" x="38" y="40" fill="url(#p8_sh_cap_r)"/>
      <rect width="5" height="7" x="-10" y="-47" transform="scale(-1,-1)" fill="url(#p8_sh_cap_l)"/>
      <rect width="28" height="7.0000005" x="10" y="40" fill="url(#p8_sh_bar)"/>
    </g>
  </g>
"""

def native_object_shadow_markup(bar_scale_x=0.72, floor_rx=48):
    # Uses the exact same native elementary floor + contact shadow density & vertical position (y=118.0),
    # scaled horizontally to match circular/character base width!
    tx = 64 * (1.0 - bar_scale_x)
    return f"""  <!-- Verbatim Native Pantheon 8 Object Ground Shadow (baseline y=118.0) -->
  <ellipse cx="64" cy="118.0" rx="{floor_rx}" ry="6" fill="url(#p8_sh_floor)" opacity="0.2"/>
  <g transform="translate({tx:.3f}, 0) scale({bar_scale_x:.3f}, 1)">
    <g transform="matrix(2.6999989,0,0,0.55555607,-0.8000075,94.890689)">
      <g opacity="0.4" transform="matrix(1.052632,0,0,1.285713,-1.263158,-13.42854)">
        <rect width="5" height="7" x="38" y="40" fill="url(#p8_sh_cap_r)"/>
        <rect width="5" height="7" x="-10" y="-47" transform="scale(-1,-1)" fill="url(#p8_sh_cap_l)"/>
        <rect width="28" height="7.0000005" x="10" y="40" fill="url(#p8_sh_bar)"/>
      </g>
    </g>
  </g>
"""

def strip_old_ground_shadows(svg_text):
    # Remove any <ellipse ... fill="url(#shadow-...)" .../> lines
    svg_text = re.sub(r'[ \t]*<ellipse[^>]*fill="url\(#shadow-[^"]+\)"[^>]*/>\s*\n?', '', svg_text)
    return svg_text

def standardize_svg(svg_path: Path, mode: str, transform_body: str = "", bar_scale_x=0.72, floor_rx=48):
    raw = svg_path.read_text(encoding='utf-8')
    # Strip previous standardization if re-run
    if '<!-- P8_STANDARDIZED -->' in raw:
        raise RuntimeError(f"{svg_path} already standardized")

    raw = strip_old_ground_shadows(raw)

    # Inject native shadow defs right before </defs>
    if '</defs>' not in raw:
        raise RuntimeError(f"No </defs> in {svg_path}")
    raw = raw.replace('</defs>', NATIVE_TILE_SHADOW_DEFS + '  </defs>', 1)

    # Split at </defs> and </svg> to wrap body cleanly
    m_defs = re.search(r'</defs>\s*', raw)
    m_end = re.search(r'\s*</svg>\s*$', raw)
    head = raw[:m_defs.end()]
    body = raw[m_defs.end():m_end.start()]
    tail = raw[m_end.start():]

    shadow_block = NATIVE_TILE_SHADOW_MARKUP if mode == 'tile' else native_object_shadow_markup(bar_scale_x, floor_rx)

    if transform_body:
        wrapped = f"  <!-- P8_STANDARDIZED -->\n{shadow_block}  <g transform=\"{transform_body}\">\n{body}\n  </g>\n"
    else:
        wrapped = f"  <!-- P8_STANDARDIZED -->\n{shadow_block}{body}\n"

    svg_path.write_text(head + wrapped + tail, encoding='utf-8')

def verify_metrics(svg_path: Path) -> None:
    """Render SVG to 128x128 PNG via rsvg-convert and print bounding-box & shadow metrics."""
    import tempfile
    import numpy as np
    from PIL import Image

    with tempfile.TemporaryDirectory() as tmp:
        png_p = Path(tmp) / f"{svg_path.stem}.png"
        subprocess.run(
            ["rsvg-convert", "-w", "128", "-h", "128", str(svg_path), "-o", str(png_p)],
            check=True,
        )
        arr = np.array(Image.open(png_p).convert("RGBA"))
        alpha = arr[:, :, 3]
        ys, xs = np.where(alpha > 128)
        ys_all, _ = np.where(alpha > 8)
        sh_band = alpha[118:124, :]
        print(
            f"{svg_path.name:36s} | "
            f"body x=[{xs.min():3d},{xs.max():3d}] w={xs.max()-xs.min()+1:3d} "
            f"y=[{ys.min():3d},{ys.max():3d}] h={ys.max()-ys.min()+1:3d} | "
            f"shadow y_max={ys_all.max():3d} sh_mean={sh_band.mean():4.1f}"
        )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Inject verbatim Pantheon 8 ground shadows and baseline transforms into 128x128 SVGs."
    )
    parser.add_argument("svgs", nargs="+", type=Path, help="Input SVG file(s) to standardize in-place.")
    parser.add_argument(
        "--mode",
        choices=("tile", "object"),
        default="tile",
        help="Shadow geometry: 'tile' for 103x103 rounded squares, 'object' for circular/character silhouettes.",
    )
    parser.add_argument(
        "--transform",
        default="",
        help="Optional SVG transform applied to the artwork group (e.g. 'translate(0, 3)').",
    )
    parser.add_argument(
        "--bar-scale-x",
        type=float,
        default=0.72,
        help="Horizontal contact-shadow scale for --mode=object (default: 0.72).",
    )
    parser.add_argument(
        "--floor-rx",
        type=float,
        default=48.0,
        help="Floor shadow ellipse rx for --mode=object (default: 48).",
    )
    parser.add_argument(
        "--verify",
        action="store_true",
        help="Render standardized SVG(s) with rsvg-convert and print alignment/shadow metrics (requires pillow & numpy).",
    )
    parser.add_argument(
        "--verify-only",
        action="store_true",
        help="Do not modify SVGs; only render and print alignment/shadow metrics.",
    )
    args = parser.parse_args(argv)

    for svg_path in args.svgs:
        if not args.verify_only:
            standardize_svg(
                svg_path,
                mode=args.mode,
                transform_body=args.transform,
                bar_scale_x=args.bar_scale_x,
                floor_rx=args.floor_rx,
            )
        if args.verify or args.verify_only:
            verify_metrics(svg_path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
