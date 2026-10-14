#!/usr/bin/env python3
"""Draws the DMG window background: a dashed arrow in the dial's cool-to-hot
gradient between the app and the Applications folder, with a short hint below.

Writes Resources/dmg/background.png (1x) and background@2x.png (Retina). The
layout must match scripts/dmg-settings.py: a 600 x 400 pt window with the
icons centred at (160, 190) and (440, 190).

Regenerate with:  pip3 install pillow && python3 scripts/dmg-background.py
It uses the Inter font (https://rsms.me/inter/); pass a .ttf path with --font.
"""
import argparse
import os

from PIL import Image, ImageDraw, ImageFont

WIDTH, HEIGHT = 600, 400                 # window content, in points
BACKGROUND = (236, 236, 236)             # Finder-like light grey
CAPTION = "Drag CheckUrThermals to Applications to install"
CAPTION_COLOR = (110, 110, 115)  # ~4.6:1 on the background
# Palette.dialCool / dialMid / dialHot (light appearance) from Theme.swift.
GRADIENT = [(0.0, (0, 122, 255)), (0.5, (144, 97, 194)), (1.0, (240, 68, 58))]

ARROW_CENTER = (300, 190)
ARROW_WIDTH, ARROW_HEIGHT = 92, 64
SHAFT_LENGTH, SHAFT_HALF = 46, 15
STROKE, DASH, GAP = 2.0, 5.0, 4.0        # points
SUPERSAMPLE = 4                          # draw at 4x, then scale down for clean edges


def gradient(t):
    t = max(0.0, min(1.0, t))
    for (t0, c0), (t1, c1) in zip(GRADIENT, GRADIENT[1:]):
        if t <= t1:
            f = (t - t0) / (t1 - t0)
            return tuple(round(a + (b - a) * f) for a, b in zip(c0, c1))
    return GRADIENT[-1][1]


def arrow_outline():
    """Block arrow pointing right, as a closed list of points (in points)."""
    cx, cy = ARROW_CENTER
    left, right = cx - ARROW_WIDTH / 2, cx + ARROW_WIDTH / 2
    neck = left + SHAFT_LENGTH
    half = ARROW_HEIGHT / 2
    return [
        (left, cy - SHAFT_HALF), (neck, cy - SHAFT_HALF), (neck, cy - half),
        (right, cy), (neck, cy + half), (neck, cy + SHAFT_HALF), (left, cy + SHAFT_HALF),
    ]


def draw(scale, font_path):
    s = scale * SUPERSAMPLE
    image = Image.new("RGB", (WIDTH * s, HEIGHT * s), BACKGROUND)
    left = ARROW_CENTER[0] - ARROW_WIDTH / 2

    def x_fraction(x):
        return (x - left) / ARROW_WIDTH

    outline = arrow_outline()

    # A faint gradient wash inside the arrow.
    mask = Image.new("L", image.size, 0)
    ImageDraw.Draw(mask).polygon([(x * s, y * s) for x, y in outline], fill=255)
    wash = Image.new("RGB", image.size)
    wash_draw = ImageDraw.Draw(wash)
    for px in range(int(left * s), int((left + ARROW_WIDTH) * s) + 1):
        wash_draw.line([(px, 0), (px, image.height)], fill=gradient(x_fraction(px / s)))
    image.paste(Image.blend(image, wash, 0.10), mask=mask)

    # Dashed outline, each dash coloured by where it sits along the arrow.
    pen = ImageDraw.Draw(image)
    width = STROKE * s
    period = DASH + GAP
    travelled = 0.0
    closed = outline + [outline[0]]
    for (x0, y0), (x1, y1) in zip(closed, closed[1:]):
        length = ((x1 - x0) ** 2 + (y1 - y0) ** 2) ** 0.5
        position = 0.0
        while position < length:
            phase = (travelled + position) % period
            if phase < DASH:
                run = min(DASH - phase, length - position)
                a = position / length
                b = (position + run) / length
                ax, ay = x0 + (x1 - x0) * a, y0 + (y1 - y0) * a
                bx, by = x0 + (x1 - x0) * b, y0 + (y1 - y0) * b
                colour = gradient(x_fraction((ax + bx) / 2))
                pen.line([(ax * s, ay * s), (bx * s, by * s)], fill=colour, width=round(width))
                for px, py in ((ax, ay), (bx, by)):  # round caps
                    r = width / 2
                    pen.ellipse([px * s - r, py * s - r, px * s + r, py * s + r], fill=colour)
                position += run
            else:
                position += period - phase
        travelled += length

    # Caption.
    font = ImageFont.truetype(font_path, round(12.5 * s))
    try:
        font.set_variation_by_name("Medium")
    except Exception:
        pass
    pen.text((WIDTH * s / 2, 338 * s), CAPTION, font=font, fill=CAPTION_COLOR, anchor="mm")

    return image.resize((WIDTH * scale, HEIGHT * scale), Image.LANCZOS)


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
