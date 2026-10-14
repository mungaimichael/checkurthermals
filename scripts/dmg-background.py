#!/usr/bin/env python3
"""Draws the DMG window background: a scattering of little temperature gauges
and thermometers, a thin looping arrow in the dial's cool-to-hot gradient
between the app and the Applications folder, and a short hint below.

Writes Resources/dmg/background.png (1x) and background@2x.png (Retina). The
layout must match scripts/dmg-settings.py: a 600 x 400 pt window with the
icons centred at (160, 190) and (440, 190).

Regenerate with:  pip3 install pillow && python3 scripts/dmg-background.py
It uses the Inter font (https://rsms.me/inter/); pass a .ttf path with --font.
"""
import argparse
import math
import os
import random

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

WIDTH, HEIGHT = 600, 400                 # window content, in points
BACKGROUND = (236, 236, 236)             # Finder-like light grey
CAPTION = "Drag CheckUrThermals to Applications to install"
CAPTION_COLOR = (110, 110, 115)          # ~4.6:1 on the background
# Palette.dialCool / dialMid / dialHot (light appearance) from Theme.swift.
GRADIENT = [(0.0, (0, 122, 255)), (0.5, (144, 97, 194)), (1.0, (240, 68, 58))]
SUPERSAMPLE = 4                          # draw large, then scale down for clean edges

# Background pattern: how strongly the little gauges show. Raise it for a bolder
# pattern; the space around the icons, labels and arrow is always kept clear.
PATTERN_OPACITY = 0.7
PATTERN_INK = 0.42                       # glyph colour mixed toward the background
PATTERN_SPACING = 56                     # points between glyphs, before jitter
PATTERN_SEED = 7                         # change for a different scatter
CLEAR_ZONES = [                          # (centre x, centre y, radius x, radius y)
    (160, 205, 98, 102),                 # app icon and its label
    (440, 205, 98, 102),                 # Applications and its label
    (300, 180, 72, 60),                  # arrow
    (300, 338, 236, 26),                 # caption
]

# Arrow: a single loop, like a ribbon, from the app towards Applications.
ARROW_START, ARROW_END = (238, 200), (362, 196)
ARROW_LOOP = 2.1                         # loop size; above 1 makes the loop
ARROW_LIFT = 30                          # how far the loop rises above the ends
STROKE, DASH, GAP = 1.5, 4.5, 3.5        # points
HEAD_LENGTH, HEAD_ANGLE = 8.5, 30        # arrowhead arms (points, degrees)


def gradient(t):
    t = max(0.0, min(1.0, t))
    for (t0, c0), (t1, c1) in zip(GRADIENT, GRADIENT[1:]):
        if t <= t1:
            f = (t - t0) / (t1 - t0)
            return tuple(round(a + (b - a) * f) for a, b in zip(c0, c1))
    return GRADIENT[-1][1]


def mix(colour, toward, amount):
    return tuple(round(c + (t - c) * amount) for c, t in zip(colour, toward))


# ── Arrow ───────────────────────────────────────────────────────────────────

def arrow_path(samples=400):
    """Points along a prolate cycloid (one loop), fitted between start and end."""
    d = ARROW_LOOP
    raw = []
    for i in range(samples + 1):
        t = -math.pi + 2 * math.pi * i / samples
        raw.append((t - d * math.sin(t), -d * math.cos(t)))
    (x0, _), (x1, _) = raw[0], raw[-1]
    top = min(y for _, y in raw)
    end_y = raw[0][1]
    (sx, sy), (ex, ey) = ARROW_START, ARROW_END
    points = []
    for x, y in raw:
        f = (x - x0) / (x1 - x0)
        base_y = sy + (ey - sy) * f
        lift = (y - end_y) / (top - end_y) * ARROW_LIFT  # 0 at the ends, 1 at the loop top
        points.append((sx + (ex - sx) * f, base_y - lift))
    return points


def draw_arrow(pen, s):
    points = arrow_path()
    lengths = [0.0]
    for (ax, ay), (bx, by) in zip(points, points[1:]):
        lengths.append(lengths[-1] + math.hypot(bx - ax, by - ay))
    total = lengths[-1]
    width = round(STROKE * s)
    radius = STROKE * s / 2

    def dot(x, y, colour):
        pen.ellipse([x * s - radius, y * s - radius, x * s + radius, y * s + radius], fill=colour)

    # Dashes, coloured by how far along the arrow they are. Stop short of the tip so
    # the head reads cleanly.
    period = DASH + GAP
    for (ax, ay), (bx, by), la, lb in zip(points, points[1:], lengths, lengths[1:]):
        middle = (la + lb) / 2
        if middle > total - 3 or (middle % period) >= DASH:
            continue
        colour = gradient(middle / total)
        pen.line([(ax * s, ay * s), (bx * s, by * s)], fill=colour, width=width)
        dot(ax, ay, colour)
        dot(bx, by, colour)

    # Arrowhead: two short arms along the final direction.
    (px, py), (tx, ty) = points[-6], points[-1]
    heading = math.atan2(ty - py, tx - px)
    colour = gradient(1.0)
    for side in (-1, 1):
        angle = heading + math.pi - side * math.radians(HEAD_ANGLE)
        hx, hy = tx + HEAD_LENGTH * math.cos(angle), ty + HEAD_LENGTH * math.sin(angle)
        pen.line([(tx * s, ty * s), (hx * s, hy * s)], fill=colour, width=width)
        dot(hx, hy, colour)
    dot(tx, ty, colour)


# ── Gauge pattern ───────────────────────────────────────────────────────────

def glyph_dial(size, value, colour, s):
    """Thermostat-style ring: 270° track, a value arc and a needle."""
    px = round(size * s)
    tile = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    pen = ImageDraw.Draw(tile)
    w = max(1, round(1.4 * s))
    inset = w
    box = [inset, inset, px - inset, px - inset]
    pen.arc(box, 135, 405, fill=colour + (110,), width=w)
    pen.arc(box, 135, 135 + 270 * value, fill=colour + (255,), width=w)
    c = px / 2
    angle = math.radians(135 + 270 * value)
    r = px / 2 - inset * 3.2
    pen.line([(c, c), (c + r * math.cos(angle), c + r * math.sin(angle))], fill=colour + (255,), width=w)
    k = w * 1.3
    pen.ellipse([c - k, c - k, c + k, c + k], fill=colour + (255,))
    return tile


def glyph_meter(size, value, colour, s):
    """Half-moon gauge with ticks and a needle."""
    px = round(size * s)
    tile = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    pen = ImageDraw.Draw(tile)
    w = max(1, round(1.4 * s))
    c, base = px / 2, px * 0.68
    r = px / 2 - w
    pen.arc([c - r, base - r, c + r, base + r], 180, 360, fill=colour + (255,), width=w)
    for i in range(5):
        a = math.radians(180 + 45 * i)
        pen.line([(c + (r - 2.6 * s) * math.cos(a), base + (r - 2.6 * s) * math.sin(a)),
                  (c + (r - 0.6 * s) * math.cos(a), base + (r - 0.6 * s) * math.sin(a))],
                 fill=colour + (150,), width=max(1, round(1.0 * s)))
    a = math.radians(180 + 180 * value)
    pen.line([(c, base), (c + (r - 3.5 * s) * math.cos(a), base + (r - 3.5 * s) * math.sin(a))],
             fill=colour + (255,), width=w)
    k = w * 1.3
    pen.ellipse([c - k, base - k, c + k, base + k], fill=colour + (255,))
    return tile


def glyph_thermometer(size, value, colour, s):
    """Tube and bulb, filled to `value`."""
    px = round(size * s)
    tile = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    pen = ImageDraw.Draw(tile)
    w = max(1, round(1.3 * s))
    c = px / 2
    tube = px * 0.13
    bulb = px * 0.2
    top, bottom = px * 0.08, px - bulb * 2 - w
    pen.rounded_rectangle([c - tube, top, c + tube, bottom + bulb], radius=tube, outline=colour + (255,), width=w)
    by = px - bulb - w
    pen.ellipse([c - bulb, by - bulb, c + bulb, by + bulb], fill=colour + (255,))
    level = bottom - (bottom - top - tube) * value
    inner = max(1, tube - w * 1.6)
    pen.rounded_rectangle([c - inner, level, c + inner, by], radius=inner, fill=colour + (255,))
    for i in range(3):  # scale marks
        y = top + tube + (bottom - top - tube) * (i + 1) / 4
        pen.line([(c + tube + 1.2 * s, y), (c + tube + 3.2 * s, y)], fill=colour + (150,), width=max(1, round(0.9 * s)))
    return tile


GLYPHS = [glyph_dial, glyph_meter, glyph_thermometer]


def clear_mask(s):
    """White where the pattern may show, fading to black around icons and text."""
    mask = Image.new("L", (WIDTH * s, HEIGHT * s), 255)
    pen = ImageDraw.Draw(mask)
    for cx, cy, rx, ry in CLEAR_ZONES:
        pen.ellipse([(cx - rx) * s, (cy - ry) * s, (cx + rx) * s, (cy + ry) * s], fill=0)
    return mask.filter(ImageFilter.GaussianBlur(14 * s))


def draw_pattern(image, s):
    rng = random.Random(PATTERN_SEED)
    layer = Image.new("RGBA", image.size, (0, 0, 0, 0))
    step = PATTERN_SPACING
    rows = int(HEIGHT / step) + 2
    cols = int(WIDTH / step) + 2
    for row in range(rows):
        for col in range(cols):
            # Offset every other row so the scatter doesn't read as a grid.
            x = col * step + (step / 2 if row % 2 else 0) + rng.uniform(-9, 9)
            y = row * step + rng.uniform(-9, 9) + step * 0.42
            size = rng.uniform(15, 22)
            value = rng.uniform(0.12, 0.95)
            colour = mix(gradient(value), BACKGROUND, PATTERN_INK)
            glyph = rng.choice(GLYPHS)(size, value, colour, s)
            glyph = glyph.rotate(rng.uniform(-24, 24), resample=Image.BICUBIC, expand=True)
            layer.alpha_composite(glyph, (round(x * s - glyph.width / 2), round(y * s - glyph.height / 2)))

    alpha = layer.getchannel("A")
    alpha = ImageChops.multiply(alpha, clear_mask(s))
    alpha = alpha.point(lambda a: round(a * PATTERN_OPACITY))
    layer.putalpha(alpha)
    image.alpha_composite(layer)


# ── Compose ─────────────────────────────────────────────────────────────────

def draw(scale, font_path):
    s = scale * SUPERSAMPLE
    image = Image.new("RGBA", (WIDTH * s, HEIGHT * s), BACKGROUND + (255,))
    draw_pattern(image, s)

    pen = ImageDraw.Draw(image)
    draw_arrow(pen, s)

    font = ImageFont.truetype(font_path, round(12.5 * s))
    pen.text((WIDTH * s / 2, 338 * s), CAPTION, font=font, fill=CAPTION_COLOR, anchor="mm")

    return image.convert("RGB").resize((WIDTH * scale, HEIGHT * scale), Image.LANCZOS)


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--font", default="Inter-Medium.ttf", help="path to a .ttf for the caption")
    parser.add_argument("--out", default=os.path.join(root, "Resources", "dmg"))
    args = parser.parse_args()

    os.makedirs(args.out, exist_ok=True)
    for scale, name in ((1, "background.png"), (2, "background@2x.png")):
        path = os.path.join(args.out, name)
        image = draw(scale, args.font)
        # 72 dpi per point so Finder (and tiffutil) read the 2x image as Retina.
        image.save(path, dpi=(72 * scale, 72 * scale), optimize=True)
        print("wrote", path)


if __name__ == "__main__":
    main()
