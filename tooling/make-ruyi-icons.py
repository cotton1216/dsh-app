#!/usr/bin/env python3
"""Generate the 如意AI launcher icons from the single brand master.

Everything the launcher shows (Android's four icon styles, their legacy square and
round fallbacks, the OpenHarmony layered icon, and the notification silhouette)
is derived from `app/assets/brand/ruyi.png`, the same 1024 px master that
`app/lib/ui/shell/brand_mark.dart` draws in-app. One master, no drifting copies.

Usage:
    python3 tooling/make-ruyi-icons.py            # write every target
    python3 tooling/make-ruyi-icons.py --preview  # write a contact sheet to /tmp

The script only needs Pillow. Keep it deterministic: same master in, same bytes out.
"""

from __future__ import annotations

import argparse
import os
from dataclasses import dataclass

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MASTER = os.path.join(ROOT, "app/assets/brand/ruyi.png")
RES = os.path.join(ROOT, "app/android/app/src/main/res")
OHOS = os.path.join(ROOT, "app/ohos/entry/src/main/resources/base/media")

# Icon styles, mirroring AppIconStyle: the asset prefix, the gradient the tile
# sits on (sampled from the pre-rebrand art, unchanged) and how the mark is drawn.
STYLES = {
    "": dict(top=(255, 255, 255), bottom=(232, 242, 253), silhouette=False),
    "frost_": dict(top=(246, 251, 244), bottom=(221, 239, 230), silhouette=False),
    "night_": dict(top=(44, 61, 108), bottom=(12, 18, 45), silhouette=False),
    "ink_": dict(top=(41, 43, 48), bottom=(13, 14, 17), silhouette=True),
}

# Adaptive icons are 108 dp with a 72 dp safe zone; the mark fills a little under
# the zone so it never touches the mask, matching the old glyph's footprint.
ADAPTIVE_MARK = 0.56
LEGACY_MARK = 0.62
DENSITIES = {"mdpi": 1.0, "hdpi": 1.5, "xhdpi": 2.0, "xxhdpi": 3.0, "xxxhdpi": 4.0}

INK = (14, 143, 208, 255)


def load_master() -> Image.Image:
    mark = Image.open(MASTER).convert("RGBA")
    return mark.crop(mark.getchannel("A").getbbox())


def scaled(mark: Image.Image, height: int) -> Image.Image:
    width = max(1, round(mark.width * height / mark.height))
    return mark.resize((width, height), Image.LANCZOS)


def tint(mark: Image.Image, color) -> Image.Image:
    """A flat silhouette: the master's alpha painted in one colour."""
    flat = Image.new("RGBA", mark.size, color)
    flat.putalpha(mark.getchannel("A"))
    return flat


def gradient(size: int, top, bottom) -> Image.Image:
    """The diagonal gradient the icons have always used: light top-left to deep bottom-right."""
    small = Image.new("RGB", (size, size))
    pixels = small.load()
    span = (size - 1) * 2
    for y in range(size):
        for x in range(size):
            t = (x + y) / span
            pixels[x, y] = tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    return small.convert("RGBA")


def tile(size: int, top, bottom, round_: bool = False) -> Image.Image:
    """A square or circular gradient plate."""
    plate = gradient(size, top, bottom)
    mask = Image.new("L", (size, size), 0)
    draw = ImageDraw.Draw(mask)
    if round_:
        draw.ellipse((0, 0, size - 1, size - 1), fill=255)
    else:
        draw.rounded_rectangle((0, 0, size - 1, size - 1), radius=round(size * 0.22), fill=255)
    plate.putalpha(mask)
    return plate


def centred(canvas: Image.Image, art: Image.Image) -> Image.Image:
    canvas.alpha_composite(art, ((canvas.width - art.width) // 2, (canvas.height - art.height) // 2))
    return canvas


def adaptive_foreground(mark: Image.Image, size: int, silhouette: bool) -> Image.Image:
    art = scaled(mark, round(size * ADAPTIVE_MARK))
    if silhouette:
        art = tint(art, (255, 255, 255, 255))
    return centred(Image.new("RGBA", (size, size), (0, 0, 0, 0)), art)


def legacy_icon(mark: Image.Image, size: int, style: dict, round_: bool) -> Image.Image:
    plate = tile(size, style["top"], style["bottom"], round_)
    # On the ink plate the colour mark would smear into the near-black gradient,
    # so it goes white; the other three keep the brand colours.
    art = scaled(mark, round(size * LEGACY_MARK))
    if style["silhouette"]:
        art = tint(art, (255, 255, 255, 255))
    return centred(plate, art)


def ohos_foreground(mark: Image.Image, size: int) -> Image.Image:
    """OpenHarmony layered icons want a transparent 1024 canvas with the art in the safe zone."""
    return centred(Image.new("RGBA", (size, size), (0, 0, 0, 0)), scaled(mark, round(size * 0.56)))



# --- vector silhouettes -----------------------------------------------------
#
# Android wants two of these as vector drawables: the themed-icon layer
# (`ic_launcher_monochrome`, 108 dp) and the status-bar icon (`ic_stat_dsh`, 24 dp,
# drawn from alpha only). Rather than keep a second hand-drawn copy of the mark,
# trace the master's alpha into polygons. Marching squares at [TRACE_GRID], then
# Ramer–Douglas–Peucker so the path stays a few hundred points, which is what a
# 108 dp drawable can actually show.

TRACE_GRID = 512
TRACE_EPSILON = 0.9  # px at TRACE_GRID, roughly a tenth of a dp at 108 dp


def _segments(mask, grid):
    """Marching squares: one pass over the cells, each cell yields 0-2 segments."""
    inside = lambda x, y: mask.getpixel((x, y)) > 127
    segments = []

    def mid(a, b):
        return ((a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0)

    for y in range(grid - 1):
        for x in range(grid - 1):
            tl, tr = inside(x, y), inside(x + 1, y)
            br, bl = inside(x + 1, y + 1), inside(x, y + 1)
            case = tl | (tr << 1) | (br << 2) | (bl << 3)
            if case in (0, 15):
                continue
            t = (x + 0.5, float(y))
            r = (float(x + 1), y + 0.5)
            b = (x + 0.5, float(y + 1))
            l = (float(x), y + 0.5)
            table = {
                1: [(l, t)], 2: [(t, r)], 3: [(l, r)], 4: [(r, b)],
                5: [(l, t), (r, b)], 6: [(t, b)], 7: [(l, b)], 8: [(b, l)],
                9: [(t, b)], 10: [(t, r), (b, l)], 11: [(r, b)], 12: [(r, l)],
                13: [(t, r)], 14: [(l, t)],
            }
            segments.extend(table[case])
    return segments


def _loops(segments):
    """Chain marching-squares segments into closed loops.

    The table above hands out directed segments, and neighbouring cells do not
    always agree on the direction, so the graph is walked undirected: from a
    segment's far endpoint, take any unused segment that touches it.
    """
    def key(point):
        return (round(point[0], 3), round(point[1], 3))

    touching = {}
    for index, (a, b) in enumerate(segments):
        touching.setdefault(key(a), []).append(index)
        touching.setdefault(key(b), []).append(index)

    used = set()
    loops = []
    for index, (start, end) in enumerate(segments):
        if index in used:
            continue
        used.add(index)
        loop = [start, end]
        tail = end
        while True:
            nxt = next((i for i in touching.get(key(tail), ()) if i not in used), None)
            if nxt is None:
                break
            used.add(nxt)
            a, b = segments[nxt]
            tail = b if key(a) == key(tail) else a
            loop.append(tail)
        if len(loop) > 4:
            loops.append(loop)
    return loops


def _rdp(points, epsilon):
    """Ramer–Douglas–Peucker on an open polyline."""
    if len(points) < 3:
        return points
    (x1, y1), (x2, y2) = points[0], points[-1]
    dx, dy = x2 - x1, y2 - y1
    norm = (dx * dx + dy * dy) ** 0.5 or 1.0
    index, best = 0, -1.0
    for i in range(1, len(points) - 1):
        px, py = points[i]
        distance = abs(dy * px - dx * py + x2 * y1 - y2 * x1) / norm
        if distance > best:
            index, best = i, distance
    if best <= epsilon:
        return [points[0], points[-1]]
    left = _rdp(points[: index + 1], epsilon)
    right = _rdp(points[index:], epsilon)
    return left[:-1] + right


def silhouette_paths(mark: Image.Image, size: float, inset: float, min_fraction: float = 0.0) -> list[str]:
    """The mark's alpha as simplified polygons, laid out on a [size] square canvas."""
    grid = TRACE_GRID
    alpha = mark.getchannel("A").resize((grid, grid), Image.LANCZOS)
    loops = _loops(_segments(alpha, grid))
    floor = min_fraction * grid * grid
    if floor:
        def area(loop):
            total = 0.0
            for i in range(len(loop)):
                x1, y1 = loop[i]
                x2, y2 = loop[(i + 1) % len(loop)]
                total += x1 * y2 - x2 * y1
            return abs(total) / 2
        loops = [loop for loop in loops if area(loop) >= floor]
    inner = size * (1 - 2 * inset)
    shift = size * inset
    paths = []
    for loop in loops:
        # RDP needs two distinct ends: cut the ring at the point farthest from its
        # start, simplify both halves, and glue them back.
        ring = loop[:-1] if len(loop) > 1 and loop[0] == loop[-1] else loop
        if len(ring) < 4:
            continue
        far = max(range(1, len(ring)), key=lambda i: (ring[i][0] - ring[0][0]) ** 2 + (ring[i][1] - ring[0][1]) ** 2)
        simplified = _rdp(ring[: far + 1], TRACE_EPSILON)[:-1] + _rdp(ring[far:] + [ring[0]], TRACE_EPSILON)[:-1]
        if len(simplified) < 3:
            continue
        coords = [
            f"{p[0] * inner / grid + shift:.2f},{p[1] * inner / grid + shift:.2f}"
            for p in simplified[:-1]
        ]
        paths.append("M" + "L".join(coords) + "Z")
    return paths


def vector_drawable(size_dp: int, paths: list[str], comment: str) -> str:
    body = "\n".join(
        '    <path\n        android:fillColor="#FFFFFFFF"\n        android:fillType="evenOdd"\n'
        f'        android:pathData="{path}" />'
        for path in paths
    )
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        f"<!-- {comment} -->\n"
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
        f'    android:width="{size_dp}dp"\n'
        f'    android:height="{size_dp}dp"\n'
        f'    android:viewportWidth="{size_dp}"\n'
        f'    android:viewportHeight="{size_dp}">\n'
        f"{body}\n"
        "</vector>\n"
    )


def write(image: Image.Image, path: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    image.save(path, optimize=True)
    print("wrote", os.path.relpath(path, ROOT))


def write_text(text: str, path: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)
    print("wrote", os.path.relpath(path, ROOT))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--preview", action="store_true", help="contact sheet only")
    args = parser.parse_args()

    mark = load_master()
    if args.preview:
        sheet = Image.new("RGBA", (4 * 240 + 50, 3 * 250 + 40), (255, 255, 255, 255))
        x = 10
        for prefix, style in STYLES.items():
            sheet.alpha_composite(adaptive_foreground(mark, 240, style["silhouette"]), (x, 10))
            sheet.alpha_composite(legacy_icon(mark, 240, style, False), (x, 260))
            x += 250
        sheet.save("/tmp/ruyi-icons-preview.png")
        print("preview /tmp/ruyi-icons-preview.png")
        return

    for prefix, style in STYLES.items():
        for density, scale in DENSITIES.items():
            folder = os.path.join(RES, f"mipmap-{density}")
            canvas = round(108 * scale)
            write(adaptive_foreground(mark, canvas, style["silhouette"]), os.path.join(folder, f"ic_launcher_{prefix}foreground.png"))
            side = round(48 * scale)
            base = f"ic_launcher_{prefix.rstrip('_')}" if prefix else "ic_launcher"
            write(legacy_icon(mark, side, style, False), os.path.join(folder, f"{base}.png"))
            write(legacy_icon(mark, side, style, True), os.path.join(folder, f"{base}_round.png"))

    monochrome = silhouette_paths(mark, 108, (108 - 108 * ADAPTIVE_MARK) / 2 / 108)
    write_text(vector_drawable(108, monochrome, "Themed-icon (Android 13+) layer: the 如意AI mark's silhouette, same placement as mipmap/ic_launcher_foreground."), os.path.join(RES, "drawable/ic_launcher_monochrome.xml"))

    # The three bars inside the mark are smaller than a pixel at 24 dp; drop them so
    # the status bar gets a clean shell and chevron instead of a smudge.
    status = silhouette_paths(mark, 24, 1 / 24, min_fraction=0.02)
    write_text(vector_drawable(24, status, "Status-bar icon for all 如意AI notifications: the brand mark silhouette, cropped to fill the 22dp live area of the 24dp slot. Small icons are drawn from alpha only."), os.path.join(RES, "drawable/ic_stat_dsh.xml"))

    write(ohos_foreground(mark, 1024), os.path.join(OHOS, "foreground.png"))
    write(tile(1024, STYLES[""]["top"], STYLES[""]["bottom"]), os.path.join(OHOS, "background.png"))
    write(legacy_icon(mark, 192, STYLES[""], False), os.path.join(OHOS, "icon.png"))
    write(legacy_icon(mark, 648, STYLES[""], False), os.path.join(OHOS, "start_icon.png"))


if __name__ == "__main__":
    main()
