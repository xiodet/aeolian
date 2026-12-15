#!/usr/bin/env python3
"""Makes the app icon and the menu bar icon from the harp in Design/harp-v2.

In a small icon all eight strings melt into a gray spot: each is about one screen pixel wide.
So we keep fewer of them, draw them bolder and make the harp larger. The shape and the colors are
the same as in the design. Run: python3 scripts/make-icon.py
"""
import math
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ICON = ROOT / "Aeolian/Resources/AppIcon.icon/Assets"
MENU_BAR = ROOT / "Aeolian/Resources/Assets.xcassets/MenuBarIcon.imageset/harp.svg"

# The design has strings 0-7, from the longest to the shortest, 5 wide, and a frame 16 wide.
APP_STRINGS = [0, 2, 4, 6]
APP_STRING_WIDTH, APP_FRAME_WIDTH = 9, 17
# 1 fills the whole canvas. In Design/harp-v2/aeolian-icon-*.png the harp is smaller, 0.616.
APP_SIZE = 0.78

# The menu bar icon in Retina pixels. The harp is wider and bolder than in the design: next to the other icons
# of the menu bar it looked narrow and thin.
MENU_WIDTH, MENU_HEIGHT = 44, 36
MENU_HARP_WIDTH, MENU_HARP_HEIGHT = 32, 28
MENU_FRAME_WIDTH, MENU_STRING_WIDTH = 4, 2.4
MENU_STRINGS = [16, 9.5]  # distance from the corner of the frame, before the harp is made wider


def app_icon(look, ink):
    text = (ROOT / f"Design/harp-v2/aeolian-harp-{ink}-ink.svg").read_text()
    *strings, frame = re.findall(r'<path d="([^"]*)"', text)
    assert len(strings) == 8, f"Expected 8 strings, found {len(strings)}"
    color = re.search(r'stroke="(#\w+)"', text)[1]
    # The design puts the harp at (542.45, 567.83) with a scale of 3.5886 and turns it by 45 degrees.
    # We do the same to every point ourselves: with a turned group macOS cuts off the end of the frame.
    scale = 3.5886 * APP_SIZE
    left, top = (512 + (center - 512) * APP_SIZE for center in (542.45, 567.83))

    def place(match):
        x, y = float(match[1]), float(match[2])
        half = scale * math.sqrt(0.5)
        return f"{left + (x - y) * half:.2f} {top + (x + y) * half:.2f}"

    lines = [(strings[n], APP_STRING_WIDTH) for n in APP_STRINGS] + [(frame, APP_FRAME_WIDTH)]
    paths = "\n".join(
        f'<path d="{re.sub(r"(-?[0-9.]+) (-?[0-9.]+)", place, path)}" stroke-width="{width * scale:.2f}"/>'
        for path, width in lines
    )
    (ICON / f"harp-{look}.svg").write_text(
        '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n'
        f'<g fill="none" stroke="{color}" stroke-linecap="round" stroke-linejoin="round">\n{paths}\n</g>\n</svg>\n'
    )


def menu_bar():
    # The frame of the design with equal halves and a deeper belly, which leaves room for the strings.
    frame = [(0, 170), (50, 56), (115, 14), (136, 0), (115, -14), (50, -56), (0, -170)]
    turned = [((x - y) * math.sqrt(0.5), (x + y) * math.sqrt(0.5)) for x, y in frame]
    left, top = turned[0][0], turned[-1][1]
    size = MENU_HARP_HEIGHT - MENU_FRAME_WIDTH
    scale = size / (turned[-1][0] - left)
    points = [((x - left) * scale, (y - top) * scale) for x, y in turned]

    def place(x, y):
        wide = (MENU_HARP_WIDTH - MENU_FRAME_WIDTH) / size
        return f"{x * wide + (MENU_WIDTH - size * wide) / 2:.2f} {y + (MENU_HEIGHT - size) / 2:.2f}"

    start, *rest = (place(x, y) for x, y in points)
    path = f"M{start}" + "".join(f"Q{a} {b}" for a, b in zip(rest[::2], rest[1::2]))
    line = []
    for a, b, c in zip(points[::2], points[1::2], points[2::2]):
        for i in range(201):
            t = i / 200
            line.append(tuple((1 - t) ** 2 * p + 2 * t * (1 - t) * q + t * t * r for p, q, r in zip(a, b, c)))

    corner = max(x + y for x, y in line)
    strings = ""
    for distance in MENU_STRINGS:
        total = corner - distance
        inside = [x for x, y in line if x + y >= total]
        strings += (
            f'  <path d="M{place(min(inside), total - min(inside))}L{place(max(inside), total - max(inside))}"'
            f' stroke-width="{MENU_STRING_WIDTH}"/>\n'
        )
    MENU_BAR.write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{MENU_WIDTH // 2}" height="{MENU_HEIGHT // 2}"'
        f' viewBox="0 0 {MENU_WIDTH} {MENU_HEIGHT}" fill="none" stroke="#000">\n'
        f'  <path d="{path}" stroke-width="{MENU_FRAME_WIDTH}" stroke-linecap="round" stroke-linejoin="round"/>\n'
        f"{strings}</svg>\n"
    )


app_icon("light", ink="dark")
app_icon("dark", ink="light")
menu_bar()
