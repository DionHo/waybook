#!/usr/bin/env python3
"""Draws the app icon (a route with a start dot and an end pin on a teal gradient).

Run from the repository root: python3 tools/make_icons.py
Writes 1024x1024 RGB PNGs (no alpha: App Store Connect rejects transparent iOS icons).
The watch icon keeps everything inside the central circle that watchOS masks to.
"""
from PIL import Image, ImageDraw

SIZE = 1024
SCALE = 4  # draw large, then downsample for smooth edges
TOP = (14, 124, 117)      # teal
BOTTOM = (28, 63, 110)    # deep blue
ROUTE = (255, 255, 255)
PIN = (255, 196, 92)      # warm amber, the "you are here" end


def gradient(size):
    img = Image.new("RGB", (size, size))
    px = img.load()
    for y in range(size):
        t = y / (size - 1)
        row = tuple(round(TOP[i] + (BOTTOM[i] - TOP[i]) * t) for i in range(3))
        for x in range(size):
            px[x, y] = row
    return img


def bezier(points, steps=400):
    (x0, y0), (x1, y1), (x2, y2), (x3, y3) = points
    out = []
    for i in range(steps + 1):
        t = i / steps
        a, b, c, d = (1 - t) ** 3, 3 * (1 - t) ** 2 * t, 3 * (1 - t) * t ** 2, t ** 3
        out.append((a * x0 + b * x1 + c * x2 + d * x3, a * y0 + b * y1 + c * y2 + d * y3))
    return out


def draw_icon(inset):
    """inset: fraction of the canvas kept free around the motif."""
    s = SIZE * SCALE
    img = gradient(s)
    d = ImageDraw.Draw(img)

    def p(x, y):
        # Map motif coordinates (0..1) into the inset square.
        return (s * (inset + x * (1 - 2 * inset)), s * (inset + y * (1 - 2 * inset)))

    start, end = (0.16, 0.80), (0.80, 0.24)
    route = bezier([p(*start), p(0.62, 0.92), p(0.30, 0.30), p(*end)])
    width = int(s * 0.055 * (1 - 2 * inset))
    # Stamping discs along the curve gives a smooth stroke; PIL's wide polylines notch.
    r = width / 2
    for pt in route:
        d.ellipse([pt[0] - r, pt[1] - r, pt[0] + r, pt[1] + r], fill=ROUTE)

    # Start: a ring.
    cx, cy = p(*start)
    r = s * 0.065 * (1 - 2 * inset)
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=ROUTE)
    r2 = r * 0.5
    d.ellipse([cx - r2, cy - r2, cx + r2, cy + r2], fill=BOTTOM)

    # End: a pin.
    ex, ey = p(*end)
    pr = s * 0.095 * (1 - 2 * inset)
    tip = (ex, ey + pr * 1.9)
    d.polygon([(ex - pr * 0.82, ey + pr * 0.55), (ex + pr * 0.82, ey + pr * 0.55), tip], fill=PIN)
    d.ellipse([ex - pr, ey - pr, ex + pr, ey + pr], fill=PIN)
    hr = pr * 0.4
    d.ellipse([ex - hr, ey - hr, ex + hr, ey + hr], fill=TOP)

    return img.resize((SIZE, SIZE), Image.LANCZOS)


if __name__ == "__main__":
    draw_icon(0.12).save("WaybookPhone/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
    draw_icon(0.20).save("WaybookWatch/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
    draw_icon(0.12).resize((256, 256), Image.LANCZOS).save("docs/icon.png")
