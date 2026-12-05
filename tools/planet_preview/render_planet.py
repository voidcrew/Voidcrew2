#!/usr/bin/env python3
"""Render headless planet dumps into 32px/tile real-sprite PNGs and contact sheets.

Reads `dump_<slug>_manifest.json` and its per-level `dump_<slug>_depth-<N>.json`
files produced by the `planet_dump` bench mode (`voidcrew/modules/rustdream_bench/planet_dump.dm`),
loads the game's `.dmi` sprites directly from the repository, and composites every
level in BYOND SIDE_MAP plane/layer order without re-implementing smoothing.

Usage:
    py -3.11 tools/planet_preview/render_planet.py <dump_dir_or_manifest.json> --out <output_dir>
    py -3.11 tools/planet_preview/render_planet.py <manifest.json> --out <output_dir> --spawns
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import io
import json
import math
import time
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from PIL import Image, ImageColor, ImageDraw, ImageFont

REPO_ROOT = Path(__file__).resolve().parents[2]
TILE_PX = 32

# BYOND / Voidcrew plane & layer constants (code/__DEFINES/layers.dm).
PLANE_RANGE = 100
FLOAT_PLANE = -32767
FLOAT_LAYER = -1
TOPDOWN_LAYER = 10000

TRANSPARENT_FLOOR_PLANE = -10
FLOOR_PLANE = -6
WALL_PLANE = -5
GAME_PLANE = -4
ABOVE_GAME_PLANE = -3
LIGHTING_PLANE = 10
ABOVE_LIGHTING_PLANE = 23
HIGH_GAME_PLANE = 27

SKIP_PLANES = {
    -45,  # FIELD_OF_VISION_BLOCKER_PLANE
    -40,  # CLICKCATCHER_PLANE
    -20,  # PLANE_SPACE_PARALLAX
    -12,  # DISPLACEMENT_PLANE
    -11,  # RENDER_PLANE_TRANSPARENT
    -1,   # RENDER_PLANE_GAME_WORLD
    1,    # WEATHER_PLANE
    4,    # GHOST_PLANE
    5,    # POINT_PLANE
}

# Appearance flags (BYOND built-in bitmask).
RESET_COLOR = 2
RESET_ALPHA = 4
RESET_TRANSFORM = 8

# Blend modes.
BLEND_DEFAULT = 0
BLEND_OVERLAY = 1
BLEND_ADD = 2
BLEND_SUBTRACT = 3
BLEND_MULTIPLY = 4
BLEND_INSET_OVERLAY = 5

# BYOND DMI direction slot tables (SOUTH=2, NORTH=1, EAST=4, WEST=8, SE=6, SW=10, NE=5, NW=9).
DIR_SLOT_4 = {2: 0, 1: 1, 4: 2, 8: 3, 6: 0, 10: 0, 5: 1, 9: 1}
DIR_SLOT_8 = {2: 0, 1: 1, 4: 2, 8: 3, 6: 4, 10: 5, 5: 6, 9: 7}


def is_visual_plane(norm_plane: float) -> bool:
    p = int(round(norm_plane))
    if p == HIGH_GAME_PLANE or p == ABOVE_LIGHTING_PLANE:
        return True
    if p >= LIGHTING_PLANE:
        return False
    if p in SKIP_PLANES:
        return False
    return True


def make_missing_marker(width: int = TILE_PX, height: int = TILE_PX) -> Image.Image:
    """Magenta-free high-visibility hazard marker for missing DMI files or icon_states."""
    w = max(8, width)
    h = max(8, height)
    img = Image.new("RGBA", (w, h), (28, 35, 49, 255))
    draw = ImageDraw.Draw(img)
    # Amber-gold diagonal hazard stripes (zero magenta).
    stripe = max(4, min(w, h) // 6)
    for offset in range(-h, w + h, stripe * 2):
        draw.polygon(
            [
                (offset, 0),
                (offset + stripe, 0),
                (offset + stripe - h, h),
                (offset - h, h),
            ],
            fill=(255, 184, 0, 255),
        )
    # Dark inner plaque with crisp cyan border and bold X.
    pad = max(2, min(w, h) // 8)
    draw.rectangle([0, 0, w - 1, h - 1], outline=(0, 229, 255, 255), width=2)
    draw.rectangle([pad + 2, pad + 2, w - pad - 3, h - pad - 3], fill=(20, 26, 38, 235), outline=(0, 229, 255, 255))
    draw.line([(pad + 4, pad + 4), (w - pad - 5, h - pad - 5)], fill=(255, 210, 48, 255), width=2)
    draw.line([(w - pad - 5, pad + 4), (pad + 4, h - pad - 5)], fill=(255, 210, 48, 255), width=2)
    return img


@dataclass(frozen=True)
class DmiState:
    name: str
    start_index: int
    dirs: int
    frames: int
    movement: bool


class DmiFile:
    """Parser for BYOND .dmi PNG sprite sheets (supporting multi-dir, multi-size, movement states)."""

    def __init__(self, image: Image.Image) -> None:
        desc = image.text.get("Description", "")
        self.icon_w = TILE_PX
        self.icon_h = TILE_PX
        self.states: dict[str, DmiState] = {}
        self.movement_states: dict[str, DmiState] = {}

        sprite_index = 0
        cur_name: str | None = None
        dirs = 1
        frames = 1
        movement = False

        def commit_state() -> None:
            nonlocal sprite_index
            if cur_name is None:
                return
            st = DmiState(cur_name, sprite_index, max(1, dirs), max(1, frames), movement)
            target = self.movement_states if movement else self.states
            target.setdefault(cur_name, st)
            sprite_index += st.dirs * st.frames

        for raw_line in desc.splitlines():
            line = raw_line.strip()
            if line.startswith("width ="):
                self.icon_w = int(line.split("=", 1)[1].strip())
            elif line.startswith("height ="):
                self.icon_h = int(line.split("=", 1)[1].strip())
            elif line.startswith("state ="):
                commit_state()
                val = line.split("=", 1)[1].strip()
                if len(val) >= 2 and val[0] == '"' and val[-1] == '"':
                    val = val[1:-1].replace('\\"', '"').replace("\\\\", "\\")
                cur_name = val
                dirs = 1
                frames = 1
                movement = False
            elif line.startswith("dirs ="):
                dirs = int(line.split("=", 1)[1].strip())
            elif line.startswith("frames ="):
                frames = int(line.split("=", 1)[1].strip())
            elif line.startswith("movement ="):
                movement = int(line.split("=", 1)[1].strip()) != 0
        commit_state()

        self.image = image.convert("RGBA")
        self.columns = max(1, self.image.width // max(1, self.icon_w))
        self._crop_cache: dict[tuple[str, int], Image.Image] = {}

    def get_sprite(self, state_name: str, direction: int) -> Image.Image | None:
        st = self.states.get(state_name)
        if st is None:
            st = self.movement_states.get(state_name)
        if st is None:
            return None
        if st.dirs <= 1:
            slot = 0
        elif st.dirs == 4:
            slot = DIR_SLOT_4.get(direction, 0)
        elif st.dirs == 8:
            slot = DIR_SLOT_8.get(direction, 0)
        else:
            slot = 0
        key = (st.name, slot if not st.movement else -(slot + 1))
        cached = self._crop_cache.get(key)
        if cached is not None:
            return cached
        idx = st.start_index + slot
        x = (idx % self.columns) * self.icon_w
        y = (idx // self.columns) * self.icon_h
        if x + self.icon_w > self.image.width or y + self.icon_h > self.image.height:
            return None
        crop = self.image.crop((x, y, x + self.icon_w, y + self.icon_h))
        self._crop_cache[key] = crop
        return crop


class DmiCache:
    """Repository + inline base64 DMI loader with caching."""

    def __init__(self, repo_root: Path, inline_icons: dict[str, str] | None = None) -> None:
        self.repo_root = repo_root
        self.inline_icons = inline_icons or {}
        self._files: dict[str, DmiFile | None] = {}

    def load(self, icon_ref: str) -> DmiFile | None:
        norm = icon_ref.replace("\\", "/")
        if norm in self._files:
            return self._files[norm]
        if norm in self.inline_icons:
            raw = base64.b64decode(self.inline_icons[norm])
            with Image.open(io.BytesIO(raw)) as img:
                dmi = DmiFile(img)
            self._files[norm] = dmi
            return dmi
        rel = norm.lstrip("./")
        full = self.repo_root / rel
        if full.is_file():
            with Image.open(full) as img:
                dmi = DmiFile(img)
            self._files[norm] = dmi
            return dmi
        self._files[norm] = None
        return None


def parse_color_rgba(color: Any) -> tuple[float, float, float, float] | None:
    """Parse a DM color string into normalized (r, g, b, a) multipliers, or None if not a simple color."""
    if not isinstance(color, str):
        return None
    s = color.strip()
    if not s:
        return None
    if s.startswith("#"):
        hex_part = s[1:]
        if len(hex_part) == 3:
            r = int(hex_part[0] * 2, 16)
            g = int(hex_part[1] * 2, 16)
            b = int(hex_part[2] * 2, 16)
            return (r / 255.0, g / 255.0, b / 255.0, 1.0)
        if len(hex_part) == 4:
            r = int(hex_part[0] * 2, 16)
            g = int(hex_part[1] * 2, 16)
            b = int(hex_part[2] * 2, 16)
            a = int(hex_part[3] * 2, 16)
            return (r / 255.0, g / 255.0, b / 255.0, a / 255.0)
        if len(hex_part) == 6:
            r = int(hex_part[0:2], 16)
            g = int(hex_part[2:4], 16)
            b = int(hex_part[4:6], 16)
            return (r / 255.0, g / 255.0, b / 255.0, 1.0)
        if len(hex_part) == 8:
            r = int(hex_part[0:2], 16)
            g = int(hex_part[2:4], 16)
            b = int(hex_part[4:6], 16)
            a = int(hex_part[6:8], 16)
            return (r / 255.0, g / 255.0, b / 255.0, a / 255.0)
    try:
        rgb = ImageColor.getrgb(s)
        if len(rgb) == 4:
            return (rgb[0] / 255.0, rgb[1] / 255.0, rgb[2] / 255.0, rgb[3] / 255.0)
        return (rgb[0] / 255.0, rgb[1] / 255.0, rgb[2] / 255.0, 1.0)
    except ValueError:
        return None


def color_to_5x4(color: Any) -> tuple[float, ...] | None:
    """Convert any DM color (hex/name string or 9/12/16/20-element color matrix) to a 20-float 5x4 RGBA matrix.

    Row-vector convention matching BYOND: [r, g, b, a, 1] * M -> [r', g', b', a'].
    Returns None for identity / null.
    """
    if color is None or color == "":
        return None
    if isinstance(color, str):
        rgba = parse_color_rgba(color)
        if rgba is None:
            return None
        r, g, b, a = rgba
        if abs(r - 1.0) < 1e-5 and abs(g - 1.0) < 1e-5 and abs(b - 1.0) < 1e-5 and abs(a - 1.0) < 1e-5:
            return None
        return (
            r, 0.0, 0.0, 0.0,
            0.0, g, 0.0, 0.0,
            0.0, 0.0, b, 0.0,
            0.0, 0.0, 0.0, a,
            0.0, 0.0, 0.0, 0.0,
        )
    if isinstance(color, (list, tuple)):
        m = [float(x) for x in color]
        n = len(m)
        if n == 9:
            return (
                m[0], m[1], m[2], 0.0,
                m[3], m[4], m[5], 0.0,
                m[6], m[7], m[8], 0.0,
                0.0, 0.0, 0.0, 1.0,
                0.0, 0.0, 0.0, 0.0,
            )
        if n == 12:
            return (
                m[0], m[1], m[2], 0.0,
                m[3], m[4], m[5], 0.0,
                m[6], m[7], m[8], 0.0,
                0.0, 0.0, 0.0, 1.0,
                m[9], m[10], m[11], 0.0,
            )
        if n == 16:
            return tuple(m) + (0.0, 0.0, 0.0, 0.0)
        if n == 20:
            return tuple(m)
    return None


def combine_color_5x4(child: tuple[float, ...] | None, parent: tuple[float, ...] | None) -> tuple[float, ...] | None:
    """Apply child color transform then parent color transform (BYOND overlay inheritance)."""
    if child is None:
        return parent
    if parent is None:
        return child
    # Row-vector multiplication of augmented 5x5 matrices (last column [0,0,0,0,1]).
    out = [0.0] * 20
    for row in range(5):
        c0 = child[row * 4 + 0]
        c1 = child[row * 4 + 1]
        c2 = child[row * 4 + 2]
        c3 = child[row * 4 + 3]
        for col in range(4):
            val = (
                c0 * parent[0 * 4 + col]
                + c1 * parent[1 * 4 + col]
                + c2 * parent[2 * 4 + col]
                + c3 * parent[3 * 4 + col]
            )
            if row == 4:
                val += parent[4 * 4 + col]
            out[row * 4 + col] = val
    return tuple(out)


def is_diagonal_color(m: tuple[float, ...]) -> tuple[float, float, float, float] | None:
    """Return (r, g, b, a) if matrix is pure channel scaling with zero offsets."""
    for idx, val in enumerate(m):
        if idx in (0, 5, 10, 15):
            continue
        if abs(val) > 1e-5:
            return None
    return (m[0], m[5], m[10], m[15])


def apply_color_and_alpha(sprite: Image.Image, color_m: tuple[float, ...] | None, alpha: float) -> Image.Image:
    """Apply optional 5x4 color matrix and scalar alpha (0..255) to an RGBA sprite."""
    a_scale = max(0.0, min(1.0, alpha / 255.0))
    if color_m is None and abs(a_scale - 1.0) < 1e-5:
        return sprite
    r_ch, g_ch, b_ch, a_ch = sprite.split()
    if color_m is None:
        a_lut = [int(round(i * a_scale)) for i in range(256)]
        return Image.merge("RGBA", (r_ch, g_ch, b_ch, a_ch.point(a_lut)))
    diag = is_diagonal_color(color_m)
    if diag is not None:
        rm, gm, bm, am = diag
        am_total = am * a_scale
        r_lut = [max(0, min(255, int(round(i * rm)))) for i in range(256)]
        g_lut = [max(0, min(255, int(round(i * gm)))) for i in range(256)]
        b_lut = [max(0, min(255, int(round(i * bm)))) for i in range(256)]
        a_lut = [max(0, min(255, int(round(i * am_total)))) for i in range(256)]
        return Image.merge("RGBA", (r_ch.point(r_lut), g_ch.point(g_lut), b_ch.point(b_lut), a_ch.point(a_lut)))
    # General 5x4 color matrix (rare; cached per unique sprite+matrix).
    m = color_m
    src = sprite.get_flattened_data() if hasattr(sprite, "get_flattened_data") else sprite.getdata()
    out_pixels = []
    for r, g, b, a in src:
        if a == 0 and abs(m[19]) < 1e-5:
            out_pixels.append((0, 0, 0, 0))
            continue
        rf, gf, bf, af = r / 255.0, g / 255.0, b / 255.0, a / 255.0
        nr = rf * m[0] + gf * m[4] + bf * m[8] + af * m[12] + m[16]
        ng = rf * m[1] + gf * m[5] + bf * m[9] + af * m[13] + m[17]
        nb = rf * m[2] + gf * m[6] + bf * m[10] + af * m[14] + m[18]
        na = (rf * m[3] + gf * m[7] + bf * m[11] + af * m[15] + m[19]) * a_scale
        out_pixels.append((
            max(0, min(255, int(round(nr * 255.0)))),
            max(0, min(255, int(round(ng * 255.0)))),
            max(0, min(255, int(round(nb * 255.0)))),
            max(0, min(255, int(round(na * 255.0)))),
        ))
    out = Image.new("RGBA", sprite.size)
    out.putdata(out_pixels)
    return out


def combine_transform(
    child: tuple[float, float, float, float, float, float] | None,
    parent: tuple[float, float, float, float, float, float] | None,
) -> tuple[float, float, float, float, float, float] | None:
    """Compose BYOND 2D affine matrices: apply child first, then parent."""
    if child is None:
        return parent
    if parent is None:
        return child
    ca, cb, cc, cd, ce, cf = child
    pa, pb, pc, pd, pe, pf = parent
    return (
        pa * ca + pb * cd,
        pa * cb + pb * ce,
        pa * cc + pb * cf + pc,
        pd * ca + pe * cd,
        pd * cb + pe * ce,
        pd * cc + pe * cf + pf,
    )


def normalize_transform(raw: Any) -> tuple[float, float, float, float, float, float] | None:
    if not isinstance(raw, (list, tuple)) or len(raw) != 6:
        return None
    a, b, c, d, e, f = (float(v) for v in raw)
    if (
        abs(a - 1.0) < 1e-5
        and abs(b) < 1e-5
        and abs(c) < 1e-5
        and abs(d) < 1e-5
        and abs(e - 1.0) < 1e-5
        and abs(f) < 1e-5
    ):
        return None
    return (a, b, c, d, e, f)


def apply_transform(
    sprite: Image.Image,
    transform: tuple[float, float, float, float, float, float] | None,
) -> tuple[Image.Image, float, float]:
    """Apply BYOND transform matrix around sprite center.

    Returns `(transformed_image, extra_pil_dx, extra_pil_dy)` where extra_pil_dx/dy
    are added to the sprite's untransformed PIL top-left corner `(pil_x, pil_y)`.
    """
    if transform is None:
        return sprite, 0.0, 0.0
    a, b, c, d, e, f = transform
    # Fast path: pure translation (99% of planet sprites: smoothrocks -4,-4; grass/mycelial -9,-9).
    if abs(a - 1.0) < 1e-5 and abs(b) < 1e-5 and abs(d) < 1e-5 and abs(e - 1.0) < 1e-5:
        return sprite, c, -f

    w, h = sprite.size
    # Linear matrix in PIL top-down coordinates (y_pil = -y_byond):
    # [x_p'] = [ a  -b ] [x_p]
    # [y_p']   [-d   e ] [y_p]
    m00, m01 = a, -b
    m10, m11 = -d, e
    det = m00 * m11 - m01 * m10
    if abs(det) < 1e-6:
        return sprite, c, -f

    cx, cy = w * 0.5, h * 0.5
    corners = [(-cx, -cy), (cx, -cy), (cx, cy), (-cx, cy)]
    tc = [(m00 * x + m01 * y, m10 * x + m11 * y) for x, y in corners]
    min_x = math.floor(min(x for x, _ in tc))
    max_x = math.ceil(max(x for x, _ in tc))
    min_y = math.floor(min(y for _, y in tc))
    max_y = math.ceil(max(y for _, y in tc))
    new_w = max(1, max_x - min_x)
    new_h = max(1, max_y - min_y)

    # Inverse mapping from destination (dx, dy) in [0..new_w, 0..new_h] to source (sx, sy).
    inv00 = m11 / det
    inv01 = -m01 / det
    inv10 = -m10 / det
    inv11 = m00 / det
    # Destination pixel (dx, dy) has center-relative coords (dx + min_x, dy + min_y).
    # Source coord = inv * (dx + min_x, dy + min_y) + (cx, cy).
    tx = inv00 * min_x + inv01 * min_y + cx
    ty = inv10 * min_x + inv11 * min_y + cy
    transformed = sprite.transform(
        (new_w, new_h),
        Image.Transform.AFFINE,
        (inv00, inv01, tx, inv10, inv11, ty),
        resample=Image.Resampling.NEAREST,
    )
    # Untransformed top-left was (center_x - cx, center_y - cy).
    # New top-left is (center_x + c + min_x, center_y - f + min_y).
    # Delta from untransformed top-left:
    extra_dx = cx + min_x + c
    extra_dy = cy + min_y - f
    return transformed, extra_dx, extra_dy


def blit_rgba(canvas: Image.Image, sprite: Image.Image, x: int, y: int, blend_mode: int = 0) -> None:
    """Alpha-composite (or blend) `sprite` onto `canvas` at `(x, y)` with full edge clipping."""
    cw, ch = canvas.size
    sw, sh = sprite.size
    if x >= cw or y >= ch or x + sw <= 0 or y + sh <= 0:
        return
    src_x0 = max(0, -x)
    src_y0 = max(0, -y)
    src_x1 = min(sw, cw - x)
    src_y1 = min(sh, ch - y)
    dst_x0 = max(0, x)
    dst_y0 = max(0, y)
    if src_x1 <= src_x0 or src_y1 <= src_y0:
        return
    patch = sprite if (src_x0 == 0 and src_y0 == 0 and src_x1 == sw and src_y1 == sh) else sprite.crop(
        (src_x0, src_y0, src_x1, src_y1)
    )
    if blend_mode in (BLEND_DEFAULT, BLEND_OVERLAY):
        canvas.alpha_composite(patch, (dst_x0, dst_y0))
        return
    # Additive / multiply / subtract blend modes (rare on fullbright game planes).
    dst_box = (dst_x0, dst_y0, dst_x0 + patch.width, dst_y0 + patch.height)
    bg = canvas.crop(dst_box)
    bg_px = list(bg.get_flattened_data() if hasattr(bg, "get_flattened_data") else bg.getdata())
    fg_px = list(patch.get_flattened_data() if hasattr(patch, "get_flattened_data") else patch.getdata())
    out_px = []
    for (br, bgc, bb, ba), (fr, fg, fb, fa) in zip(bg_px, fg_px):
        if fa == 0:
            out_px.append((br, bgc, bb, ba))
            continue
        af = fa / 255.0
        if blend_mode == BLEND_ADD:
            nr = min(255, int(round(br + fr * af)))
            ng = min(255, int(round(bgc + fg * af)))
            nb = min(255, int(round(bb + fb * af)))
            out_px.append((nr, ng, nb, max(ba, fa)))
        elif blend_mode == BLEND_MULTIPLY:
            nr = int(round(br * (1.0 - af + af * (fr / 255.0))))
            ng = int(round(bgc * (1.0 - af + af * (fg / 255.0))))
            nb = int(round(bb * (1.0 - af + af * (fb / 255.0))))
            out_px.append((nr, ng, nb, max(ba, fa)))
        elif blend_mode == BLEND_SUBTRACT:
            nr = max(0, int(round(br - fr * af)))
            ng = max(0, int(round(bgc - fg * af)))
            nb = max(0, int(round(bb - fb * af)))
            out_px.append((nr, ng, nb, max(ba, fa)))
        else:
            nr = int(round(br * (1.0 - af) + fr * af))
            ng = int(round(bgc * (1.0 - af) + fg * af))
            nb = int(round(bb * (1.0 - af) + fb * af))
            out_px.append((nr, ng, nb, max(ba, fa)))
    out = Image.new("RGBA", bg.size)
    out.putdata(out_px)
    canvas.paste(out, dst_box)


class SpriteResolver:
    """Resolves, tints, transforms, and caches sprites; records every missing sprite."""

    def __init__(self, dmis: DmiCache) -> None:
        self.dmis = dmis
        self._effect_cache: dict[tuple, tuple[Image.Image, float, float]] = {}
        self._missing_marker = make_missing_marker(TILE_PX, TILE_PX)
        self.missing: dict[tuple[str, str, int, str], dict[str, Any]] = {}

    def record_missing(
        self,
        icon: str,
        icon_state: str,
        direction: int,
        reason: str,
        atom_type: str,
        depth: int,
        tx: int,
        ty: int,
    ) -> None:
        key = (icon, icon_state, direction, reason)
        rec = self.missing.get(key)
        if rec is None:
            rec = {
                "icon": icon,
                "icon_state": icon_state,
                "dir": direction,
                "reason": reason,
                "count": 0,
                "types": Counter(),
                "sample": [depth, tx, ty],
            }
            self.missing[key] = rec
        rec["count"] += 1
        rec["types"][atom_type] += 1

    def resolve(
        self,
        icon: str,
        icon_state: str,
        direction: int,
        color_m: tuple[float, ...] | None,
        alpha: float,
        transform: tuple[float, float, float, float, float, float] | None,
        atom_type: str,
        depth: int,
        tx: int,
        ty: int,
    ) -> tuple[Image.Image | None, float, float, bool]:
        """Return `(image_or_None, extra_pil_dx, extra_pil_dy, is_missing)`."""
        dmi = self.dmis.load(icon)
        if dmi is None:
            self.record_missing(icon, icon_state, direction, "missing_dmi", atom_type, depth, tx, ty)
            return self._missing_marker, 0.0, 0.0, True
        resolved_state = icon_state
        raw = dmi.get_sprite(resolved_state, direction)
        if raw is None:
            # In BYOND, when a DMI defines an unnamed default state "", any missing icon_state
            # falls back to "" (used by GAGS canisters/circuits and dynamic single-sprite /icons).
            if "" in dmi.states:
                resolved_state = ""
                raw = dmi.get_sprite("", direction)
            elif icon_state == "":
                # In BYOND, icon_state == "" on a valid DMI with no unnamed "" state renders nothing.
                return None, 0.0, 0.0, False
        if raw is None:
            self.record_missing(icon, icon_state, direction, "missing_state", atom_type, depth, tx, ty)
            return self._missing_marker, 0.0, 0.0, True

        ckey = tuple(round(v, 4) for v in color_m) if color_m is not None else None
        tkey = tuple(round(v, 4) for v in transform) if transform is not None else None
        akey = int(round(alpha))
        cache_key = (icon, resolved_state, direction, ckey, akey, tkey)
        cached = self._effect_cache.get(cache_key)
        if cached is not None:
            return cached[0], cached[1], cached[2], False

        tinted = apply_color_and_alpha(raw, color_m, alpha)
        final_img, extra_dx, extra_dy = apply_transform(tinted, transform)
        self._effect_cache[cache_key] = (final_img, extra_dx, extra_dy)
        return final_img, extra_dx, extra_dy, False

    def missing_report(self) -> list[dict[str, Any]]:
        rows = []
        for rec in sorted(self.missing.values(), key=lambda r: (-r["count"], r["icon"], r["icon_state"])):
            rows.append({
                "icon": rec["icon"],
                "icon_state": rec["icon_state"],
                "dir": rec["dir"],
                "reason": rec["reason"],
                "count": rec["count"],
                "types": dict(rec["types"].most_common(5)),
                "sample_depth_x_y": rec["sample"],
            })
        return rows


def flatten_appearance(
    entry: dict[str, Any],
    tx: int,
    ty: int,
    plane_offset: int,
    parent_icon: str | None,
    parent_dir: int,
    parent_plane: float,
    parent_layer: float,
    parent_px: float,
    parent_py: float,
    parent_color: tuple[float, ...] | None,
    parent_alpha: float,
    parent_transform: tuple[float, float, float, float, float, float] | None,
    atom_type: str,
    out: list[tuple],
    seq_box: list[int],
    owner_seq: int = 0,
    slot_order: int = 0,
    is_root: bool = False,
    skip_root_sprite: bool = False,
    depth_guard: int = 0,
) -> None:
    """Recursively expand an atom or overlay into flat draw commands in BYOND order."""
    if depth_guard > 6:
        return
    if entry.get("type") == "/atom/movable/immerse_overlay":
        return
    bm = int(entry.get("bm") or 0)
    if bm == BLEND_INSET_OVERLAY:
        # BLEND_INSET_OVERLAY masks strictly onto non-transparent pixels of its parent KEEP_TOGETHER
        # sprite (e.g. immerse_overlay water tinting); without offscreen parent masking it would paint
        # stray rectangles over neighboring tiles.
        return

    raw_plane = entry.get("plane")
    if raw_plane is None or raw_plane == FLOAT_PLANE:
        norm_plane = parent_plane
    else:
        norm_plane = float(raw_plane) + plane_offset * PLANE_RANGE

    if not is_root and not is_visual_plane(norm_plane):
        return

    raw_layer = entry.get("layer")
    if raw_layer is None:
        layer = parent_layer
        sub_layer = -1.0 if not is_root else 0.0
    elif float(raw_layer) < 0:
        # Negative overlay layers (e.g. -35..-7 on human mobs, -1 = FLOAT_LAYER) stay at the parent's
        # world layer and sort ascending within the parent atom.
        layer = parent_layer
        sub_layer = float(raw_layer)
    else:
        layer = float(raw_layer)
        sub_layer = 0.0

    own_icon = entry.get("icon")
    icon = own_icon if own_icon else (None if is_root else parent_icon)
    raw_state = entry.get("icon_state")
    state = "" if raw_state is None else str(raw_state)

    raw_dir = entry.get("dir")
    direction = int(raw_dir) if raw_dir else parent_dir
    if direction == 0:
        direction = 2  # SOUTH default

    px = parent_px + float(entry.get("px") or 0) + float(entry.get("pw") or 0)
    py = parent_py + float(entry.get("py") or 0) + float(entry.get("pz") or 0)

    af = int(entry.get("af") or 0)

    own_color = color_to_5x4(entry.get("color"))
    eff_color = own_color if (af & RESET_COLOR) else combine_color_5x4(own_color, parent_color)

    own_alpha = float(entry.get("alpha") if entry.get("alpha") is not None else 255)
    eff_alpha = own_alpha if (af & RESET_ALPHA) else (own_alpha * parent_alpha / 255.0)

    own_transform = normalize_transform(entry.get("transform"))
    eff_transform = own_transform if (af & RESET_TRANSFORM) else combine_transform(own_transform, parent_transform)

    underlays = entry.get("underlays") or ()
    overlays = entry.get("overlays") or ()
    vis_contents = entry.get("vis_contents") or ()

    # 1. Underlays first.
    for ul in underlays:
        flatten_appearance(
            ul, tx, ty, plane_offset, icon, direction, norm_plane, layer,
            px, py, eff_color, eff_alpha, eff_transform, atom_type, out, seq_box,
            owner_seq=owner_seq, slot_order=-1, is_root=False, skip_root_sprite=False,
            depth_guard=depth_guard + 1,
        )

    # 2. Main sprite (unless openspace or empty/null overlay placeholder).
    if not skip_root_sprite and eff_alpha > 0 and is_visual_plane(norm_plane):
        has_children = bool(overlays or underlays or vis_contents)
        is_null_overlay = (not is_root) and (own_icon is None) and (raw_state is None)
        if icon is not None and not is_null_overlay:
            # Blank state on an overlay-only holder (e.g. /mob/living/carbon/human) draws nothing.
            if state != "" or not has_children:
                seq = seq_box[0]
                seq_box[0] = seq + 1
                out.append((
                    norm_plane, layer, tx, ty, owner_seq, slot_order, sub_layer, seq,
                    icon, state, direction, px, py, eff_color, eff_alpha, eff_transform, bm, atom_type,
                ))

    # 3. Overlays after main sprite.
    for ol in overlays:
        flatten_appearance(
            ol, tx, ty, plane_offset, icon, direction, norm_plane, layer,
            px, py, eff_color, eff_alpha, eff_transform, atom_type, out, seq_box,
            owner_seq=owner_seq, slot_order=1, is_root=False, skip_root_sprite=False,
            depth_guard=depth_guard + 1,
        )

    # 4. Visual contents (non-turf movable children).
    for vc in vis_contents:
        vc_owner = seq_box[0]
        seq_box[0] = vc_owner + 1
        vc_raw_layer = vc.get("layer")
        vc_floats = vc_raw_layer is None or float(vc_raw_layer) < 0
        flatten_appearance(
            vc, tx, ty, plane_offset, icon, direction, norm_plane, layer,
            px, py, eff_color, eff_alpha, eff_transform, vc.get("type") or atom_type, out, seq_box,
            owner_seq=owner_seq if vc_floats else vc_owner,
            slot_order=2 if vc_floats else 0,
            is_root=True, skip_root_sprite=False, depth_guard=depth_guard + 1,
        )


def draw_sort_key(item: tuple) -> tuple:
    """BYOND SIDE_MAP draw order:
    - Primary: normalized plane ascending
    - On FLOOR_PLANE (-6) or TOPDOWN_LAYER (>= 10000): topdown order (layer asc, -y, x, owner, slot, sub_layer, seq)
    - On non-topdown planes (WALL_PLANE, GAME_PLANE, ABOVE_GAME_PLANE): SIDE_MAP (-y, layer asc, x, owner, slot, sub_layer, seq)
    """
    norm_plane, layer, tx, ty, owner_seq, slot_order, sub_layer, seq = item[0:8]
    if norm_plane == FLOOR_PLANE or layer >= TOPDOWN_LAYER:
        return (norm_plane, 1, layer, -ty, tx, owner_seq, slot_order, sub_layer, seq)
    return (norm_plane, 0, -ty, layer, tx, owner_seq, slot_order, sub_layer, seq)


def darken_openspace_tile(patch: Image.Image) -> Image.Image:
    """Dim a lower-level 32x32 tile so it reads clearly as seen through an openspace shaft."""
    r, g, b, _a = patch.split()
    r = r.point([int(i * 0.50 + 4) for i in range(256)])
    g = g.point([int(i * 0.54 + 8) for i in range(256)])
    b = b.point([int(i * 0.62 + 14) for i in range(256)])
    a = Image.new("L", patch.size, 255)
    return Image.merge("RGBA", (r, g, b, a))


def render_level(
    level_doc: dict[str, Any],
    resolver: SpriteResolver,
    below_image: Image.Image | None = None,
) -> tuple[Image.Image, dict[str, Any]]:
    """Render one depth JSON into a full-res 32px/tile RGBA image."""
    w = int(level_doc["width"])
    h = int(level_doc["height"])
    depth = int(level_doc["depth"])
    plane_offset = int(level_doc.get("plane_offset", 0))
    palette: list[dict[str, Any]] = level_doc["tile_palette"]
    cells: list[int] = level_doc["cells"]
    objects: list[dict[str, Any]] = level_doc.get("objects") or []

    canvas = Image.new("RGBA", (w * TILE_PX, h * TILE_PX), (13, 17, 23, 255))

    # Track openspace cells so we can show darkened ground from the level below.
    openspace_coords: list[tuple[int, int]] = []
    openspace_set: set[tuple[int, int]] = set()

    # Pre-check which palette entries are openspace.
    pal_is_openspace = []
    for entry in palette:
        raw_p = entry.get("plane")
        norm_p = (float(raw_p) + plane_offset * PLANE_RANGE) if (raw_p is not None and raw_p != FLOAT_PLANE) else FLOOR_PLANE
        is_os = bool(entry.get("openspace")) or int(round(norm_p)) == TRANSPARENT_FLOOR_PLANE
        pal_is_openspace.append(is_os)

    draw_items: list[tuple] = []
    seq_box = [0]

    # Expand tiles (cells are row-major, y=0 south -> h-1 north, x=0 west -> w-1 east).
    for idx, pal_id in enumerate(cells):
        tx = idx % w
        ty = idx // w
        entry = palette[pal_id]
        is_os = pal_is_openspace[pal_id]
        if is_os:
            openspace_coords.append((tx, ty))
            openspace_set.add((tx, ty))
        owner_seq = seq_box[0]
        seq_box[0] = owner_seq + 1
        flatten_appearance(
            entry, tx, ty, plane_offset,
            parent_icon=None, parent_dir=2, parent_plane=FLOOR_PLANE, parent_layer=10006.0,
            parent_px=0.0, parent_py=0.0, parent_color=None, parent_alpha=255.0, parent_transform=None,
            atom_type=entry.get("type") or "/turf", out=draw_items, seq_box=seq_box,
            owner_seq=owner_seq, slot_order=0, is_root=True, skip_root_sprite=is_os,
        )

    # Expand placed objects and mobs.
    for obj in objects:
        tx = int(obj["x"])
        ty = int(obj["y"])
        owner_seq = seq_box[0]
        seq_box[0] = owner_seq + 1
        flatten_appearance(
            obj, tx, ty, plane_offset,
            parent_icon=None, parent_dir=2, parent_plane=GAME_PLANE, parent_layer=3.0,
            parent_px=0.0, parent_py=0.0, parent_color=None, parent_alpha=255.0, parent_transform=None,
            atom_type=obj.get("type") or "/atom/movable", out=draw_items, seq_box=seq_box,
            owner_seq=owner_seq, slot_order=0, is_root=True, skip_root_sprite=False,
        )

    # Paint openspace background first (darkened glimpse of level below + crisp abyss rim).
    if openspace_coords:
        draw_rim = ImageDraw.Draw(canvas)
        for tx, ty in openspace_coords:
            px0 = tx * TILE_PX
            py0 = (h - 1 - ty) * TILE_PX
            if below_image is not None and below_image.size == canvas.size:
                patch = below_image.crop((px0, py0, px0 + TILE_PX, py0 + TILE_PX))
                canvas.paste(darken_openspace_tile(patch), (px0, py0))
            else:
                draw_rim.rectangle([px0, py0, px0 + TILE_PX - 1, py0 + TILE_PX - 1], fill=(12, 16, 24, 255))
            # Subtle dark shadow edge wherever openspace borders solid ground.
            if (tx, ty + 1) not in openspace_set:
                draw_rim.rectangle([px0, py0, px0 + TILE_PX - 1, py0 + 2], fill=(0, 0, 0, 140))
            if (tx, ty - 1) not in openspace_set:
                draw_rim.rectangle([px0, py0 + TILE_PX - 3, px0 + TILE_PX - 1, py0 + TILE_PX - 1], fill=(0, 0, 0, 140))
            if (tx - 1, ty) not in openspace_set:
                draw_rim.rectangle([px0, py0, px0 + 2, py0 + TILE_PX - 1], fill=(0, 0, 0, 140))
            if (tx + 1, ty) not in openspace_set:
                draw_rim.rectangle([px0 + TILE_PX - 3, py0, px0 + TILE_PX - 1, py0 + TILE_PX - 1], fill=(0, 0, 0, 140))

    draw_items.sort(key=draw_sort_key)

    sprites_drawn = 0
    missing_draws = 0
    for item in draw_items:
        _plane, _layer, tx, ty, _owner, _slot, _sub, _seq, icon, state, direction, px, py, color_m, alpha, transform, bm, atom_type = item
        sprite, extra_dx, extra_dy, is_missing = resolver.resolve(
            icon, state, direction, color_m, alpha, transform, atom_type, depth, tx, ty,
        )
        if sprite is None:
            continue
        if is_missing:
            missing_draws += 1
        sw, sh = sprite.size
        # Untransformed bottom-left in BYOND = (tx*32 + px, ty*32 + py).
        # Untransformed top-left in PIL = (tx*32 + px, (h - ty)*32 - sh - py).
        # Note: apply_transform returns extra_dx/extra_dy relative to the *untransformed* top-left;
        # for transformed sprites whose dimensions changed, pass untransformed sh via dmi size!
        if transform is not None and not is_missing and (
            abs(transform[0] - 1.0) >= 1e-5 or abs(transform[1]) >= 1e-5
            or abs(transform[3]) >= 1e-5 or abs(transform[4] - 1.0) >= 1e-5
        ):
            dmi = resolver.dmis.load(icon)
            orig_h = dmi.icon_h if dmi else sh
            pil_x = int(round(tx * TILE_PX + px + extra_dx))
            pil_y = int(round((h - ty) * TILE_PX - orig_h - py + extra_dy))
        else:
            pil_x = int(round(tx * TILE_PX + px + extra_dx))
            pil_y = int(round((h - ty) * TILE_PX - sh - py + extra_dy))
        blit_rgba(canvas, sprite, pil_x, pil_y, bm)
        sprites_drawn += 1

    stats = {
        "depth": depth,
        "width": w,
        "height": h,
        "openspace_tiles": len(openspace_coords),
        "objects": len(objects),
        "sprites_drawn": sprites_drawn,
        "missing_draws": missing_draws,
    }
    return canvas, stats


def mob_marker_color(mob_type: str) -> tuple[int, int, int]:
    """Deterministic vivid magenta-free color per mob/spawner type for the optional spawns overlay."""
    digest = hashlib.md5(mob_type.encode("utf-8")).digest()
    palette = [
        (255, 96, 64),   # coral red
        (255, 200, 48),  # gold
        (64, 224, 144),  # mint green
        (56, 208, 255),  # sky cyan
        (255, 144, 48),  # amber orange
        (168, 240, 80),  # lime
        (110, 170, 255), # periwinkle
        (248, 248, 120), # pale yellow
    ]
    return palette[digest[0] % len(palette)]


def render_spawns_overlay(base_image: Image.Image, level_doc: dict[str, Any]) -> Image.Image:
    """Produce a copy of the level PNG with small colored spawn-spot markers (optional layer)."""
    w = int(level_doc["width"])
    h = int(level_doc["height"])
    spawns = level_doc.get("spawns") or []
    overlay = Image.new("RGBA", base_image.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)
    for sp in spawns:
        tx = int(sp["x"])
        ty = int(sp["y"])
        cx = tx * TILE_PX + TILE_PX // 2
        cy = (h - 1 - ty) * TILE_PX + TILE_PX // 2
        rgb = mob_marker_color(str(sp["type"]))
        r = 9
        draw.ellipse([cx - r - 2, cy - r - 2, cx + r + 2, cy + r + 2], fill=(12, 16, 24, 220))
        draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(*rgb, 240), outline=(255, 255, 255, 245), width=2)
    return Image.alpha_composite(base_image, overlay)


def load_font(size: int) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    for name in ("consola.ttf", "DejaVuSansMono.ttf", "arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def build_contact_sheet(
    manifest: dict[str, Any],
    level_images: list[tuple[int, dict[str, Any], Image.Image]],
    missing_count: int,
    panel_size: int = 738,
) -> Image.Image:
    """Place all levels side-by-side (depth 1 -> depth N) in a labeled contact sheet."""
    pad = 20
    header_h = 68
    caption_h = 46
    panels = []
    for depth, info, img in level_images:
        scale = min(panel_size / img.width, panel_size / img.height, 1.0)
        tw = max(1, int(round(img.width * scale)))
        th = max(1, int(round(img.height * scale)))
        thumb = img.resize((tw, th), Image.Resampling.LANCZOS)
        panels.append((depth, info, thumb))

    total_w = pad + sum(thumb.width + pad for _, _, thumb in panels)
    max_h = max(thumb.height for _, _, thumb in panels)
    total_h = header_h + max_h + caption_h + pad

    sheet = Image.new("RGBA", (total_w, total_h), (18, 22, 29, 255))
    draw = ImageDraw.Draw(sheet)
    font_title = load_font(22)
    font_sub = load_font(14)

    route = manifest.get("route") or {}
    route_str = route.get("route", "?")
    title = f"{manifest.get('name') or manifest.get('slug')}  ({manifest.get('planet_type')})"
    subtitle = (
        f"seed={manifest.get('seed')}  band={manifest.get('zone_band')}  "
        f"levels={len(panels)}  route={route_str}  "
        f"links={len(manifest.get('links') or [])}  missing_sprites={missing_count}"
    )
    draw.text((pad, 12), title, fill=(238, 242, 248, 255), font=font_title)
    draw.text((pad, 40), subtitle, fill=(164, 178, 198, 255), font=font_sub)

    cursor_x = pad
    for depth, info, thumb in panels:
        y0 = header_h
        draw.rectangle(
            [cursor_x - 2, y0 - 2, cursor_x + thumb.width + 1, y0 + thumb.height + 1],
            outline=(72, 86, 108, 255),
            width=2,
        )
        sheet.paste(thumb, (cursor_x, y0))
        cap1 = f"Depth {depth} (z={info.get('z')})  {info.get('width')}x{info.get('height')}"
        cap2 = (
            f"objs={info.get('object_count', 0)}  spawns={info.get('spawn_count', 0)}  "
            f"openspace={info.get('openspace_count', 0)}  links={info.get('link_count', 0)}"
        )
        draw.text((cursor_x, y0 + thumb.height + 6), cap1, fill=(224, 232, 244, 255), font=font_sub)
        draw.text((cursor_x, y0 + thumb.height + 24), cap2, fill=(148, 164, 184, 255), font=font_sub)
        cursor_x += thumb.width + pad

    return sheet


def render_manifest(
    manifest_path: Path,
    out_dir: Path,
    repo_root: Path = REPO_ROOT,
    with_spawns: bool = False,
    sheet_panel_size: int = 738,
) -> dict[str, Any]:
    """Render all levels referenced by one `dump_<slug>_manifest.json`."""
    t0 = time.monotonic()
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    dump_dir = manifest_path.parent
    slug = str(manifest["slug"])
    seed = manifest.get("seed", 0)
    levels_meta: list[dict[str, Any]] = manifest["levels"]

    dmis = DmiCache(repo_root, manifest.get("inline_icons") or {})
    resolver = SpriteResolver(dmis)

    # Load all level JSONs first, then render deepest -> surface so openspace shows the level below.
    level_docs: dict[int, dict[str, Any]] = {}
    for info in levels_meta:
        depth = int(info["depth"])
        level_path = dump_dir / info["file"]
        level_docs[depth] = json.loads(level_path.read_text(encoding="utf-8"))

    rendered_by_depth: dict[int, Image.Image] = {}
    stats_by_depth: dict[int, dict[str, Any]] = {}
    depths_desc = sorted(level_docs.keys(), reverse=True)
    for depth in depths_desc:
        below = rendered_by_depth.get(depth + 1)
        img, stats = render_level(level_docs[depth], resolver, below_image=below)
        rendered_by_depth[depth] = img
        stats_by_depth[depth] = stats

    out_dir.mkdir(parents=True, exist_ok=True)
    written_pngs: list[str] = []
    spawn_pngs: list[str] = []
    ordered_panels: list[tuple[int, dict[str, Any], Image.Image]] = []
    spawn_panels: list[tuple[int, dict[str, Any], Image.Image]] = []

    for info in sorted(levels_meta, key=lambda x: int(x["depth"])):
        depth = int(info["depth"])
        img = rendered_by_depth[depth]
        png_path = out_dir / f"{slug}_seed{seed}_depth{depth}.png"
        img.save(png_path, "PNG", compress_level=4)
        written_pngs.append(str(png_path))
        ordered_panels.append((depth, info, img))

        if with_spawns:
            sp_img = render_spawns_overlay(img, level_docs[depth])
            sp_path = out_dir / f"{slug}_seed{seed}_depth{depth}_spawns.png"
            sp_img.save(sp_path, "PNG", compress_level=4)
            spawn_pngs.append(str(sp_path))
            spawn_panels.append((depth, info, sp_img))

    missing_rows = resolver.missing_report()
    missing_total = sum(r["count"] for r in missing_rows)

    sheet = build_contact_sheet(manifest, ordered_panels, missing_total, panel_size=sheet_panel_size)
    sheet_path = out_dir / f"{slug}_seed{seed}_sheet.png"
    sheet.save(sheet_path, "PNG", compress_level=4)
    written_pngs.append(str(sheet_path))

    if with_spawns and spawn_panels:
        sp_sheet = build_contact_sheet(manifest, spawn_panels, missing_total, panel_size=sheet_panel_size)
        sp_sheet_path = out_dir / f"{slug}_seed{seed}_spawns_sheet.png"
        sp_sheet.save(sp_sheet_path, "PNG", compress_level=4)
        spawn_pngs.append(str(sp_sheet_path))

    elapsed_s = round(time.monotonic() - t0, 3)
    report = {
        "slug": slug,
        "planet_type": manifest.get("planet_type"),
        "seed": seed,
        "render_s": elapsed_s,
        "pngs": written_pngs,
        "spawn_pngs": spawn_pngs,
        "levels": [stats_by_depth[d] for d in sorted(stats_by_depth)],
        "missing_sprite_total": missing_total,
        "missing_sprites": missing_rows,
        "image_tile_check": manifest.get("image_tile_check"),
    }
    report_path = out_dir / f"{slug}_seed{seed}_render_report.json"
    report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    return report


def discover_manifests(target: Path) -> list[Path]:
    if target.is_file():
        return [target]
    if target.is_dir():
        return sorted(target.glob("dump_*_manifest.json"))
    raise FileNotFoundError(f"Dump path not found: {target}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Render planet dumps to real-sprite PNGs.")
    parser.add_argument("target", type=Path, help="dump directory or a dump_<slug>_manifest.json file")
    parser.add_argument("--out", type=Path, required=True, help="output directory for rendered PNGs")
    parser.add_argument("--repo", type=Path, default=REPO_ROOT, help="game repository root containing icons/")
    parser.add_argument("--spawns", action="store_true", help="also emit optional mob spawn-spot overlay PNGs")
    parser.add_argument("--sheet-size", type=int, default=738, help="max width/height in px per contact-sheet panel")
    args = parser.parse_args(argv)

    manifests = discover_manifests(args.target)
    if not manifests:
        print(f"No dump_*_manifest.json files found in {args.target}", file=sys.stderr)
        return 1

    all_reports = []
    for mpath in manifests:
        rep = render_manifest(
            mpath,
            args.out,
            repo_root=args.repo,
            with_spawns=args.spawns,
            sheet_panel_size=args.sheet_size,
        )
        all_reports.append(rep)
        print(
            f"[render] {rep['slug']} ({rep['planet_type']}, seed={rep['seed']}): "
            f"{len(rep['levels'])} level(s) in {rep['render_s']:.2f}s, "
            f"missing_sprites={rep['missing_sprite_total']}"
        )
        for p in rep["pngs"]:
            print(f"  PNG: {p}")
        for p in rep["spawn_pngs"]:
            print(f"  SPAWN PNG: {p}")
        if rep["missing_sprites"]:
            print("  MISSING SPRITES:")
            for row in rep["missing_sprites"]:
                print(
                    f"    - {row['reason']}: icon={row['icon']!r} state={row['icon_state']!r} "
                    f"dir={row['dir']} count={row['count']} sample={row['sample_depth_x_y']} types={row['types']}"
                )
    return 0


if __name__ == "__main__":
    import sys

    sys.exit(main())
