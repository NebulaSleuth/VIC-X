#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""gen_logo - draw the shooter demo's title, SKY RAXOR, as a PNG.

  gen_logo.py [OUT.png]         (default ../demos/art/shooter_logo.png)

128x64 on transparent, in 15 colours (one 4-bit palette bank): a small SKY
between speed lines over a large RAXOR, whose X stands taller, in red.  The
demo shows it as two 64x64 sprites side by side.  The letters are strokes in
a unit box, drawn eight times too large, slanted, filled with a vertical
gradient, shrunk, outlined and given a solid edge down and to the right.
Needs Pillow.
"""

import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

S = 8                                   # drawn this many times too large
EDGE = (4, 6, 22)                       # the outline
DEPTH = (24, 40, 110)                   # the solid edge of RAXOR
LINES = (56, 214, 226)                  # the speed lines (the panel's line colour)
STEEL = [(0, (250, 252, 255)), (.42, (120, 190, 240)), (.5, (20, 50, 120)), (.56, (190, 225, 250)), (1, (60, 110, 200))]
RED = [(0, (255, 235, 200)), (.4, (255, 110, 60)), (.5, (130, 10, 20)), (.58, (255, 90, 60)), (1, (190, 10, 40))]
PLAIN = [(0, (255, 255, 255)), (1, (90, 220, 240))]

LETTERS = {                             # strokes in a unit box, y down
    "S": [[(1, 0), (0, 0), (0, .5), (1, .5), (1, 1), (0, 1)]],
    "K": [[(0, 0), (0, 1)], [(1, 0), (.12, .52), (1, 1)]],
    "Y": [[(0, 0), (.5, .52), (1, 0)], [(.5, .52), (.5, 1)]],
    "R": [[(0, 1), (0, 0), (1, 0), (1, .5), (0, .5)], [(.4, .5), (1, 1)]],
    "A": [[(0, 1), (.5, 0), (1, 1)], [(.25, .66), (.75, .66)]],
    "X": [[(0, 0), (1, 1)], [(1, 0), (0, 1)]],
    "O": [[(0, 0), (1, 0), (1, 1), (0, 1), (0, 0)]],
}


def glyph(ch, w, h, t):
    """The letter's mask, w x h, strokes t thick; a slanting stroke runs on
    past its end, so the box cuts it to a point."""
    m = Image.new("L", (w, h))
    d = ImageDraw.Draw(m)

    def px(p):
        return (t / 2 + p[0] * (w - t), t / 2 + p[1] * (h - t))

    for stroke in LETTERS[ch]:
        for a, b in zip(stroke, stroke[1:]):
            (x0, y0), (x1, y1) = px(a), px(b)
            dx, dy = x1 - x0, y1 - y0
            n = (dx * dx + dy * dy) ** .5
            e = t / 2 if (dx == 0 or dy == 0) else t * 1.5
            ux, uy = dx / n * e, dy / n * e
            d.line([(x0 - ux, y0 - uy), (x1 + ux, y1 + uy)], fill=255, width=t)
    return m


def gradient(w, h, stops):
    """A vertical gradient; stops are (where 0-1, colour)."""
    im = Image.new("RGB", (w, h))
    d = ImageDraw.Draw(im)
    for y in range(h):
        f = y / max(1, h - 1)
        for (a, ca), (b, cb) in zip(stops, stops[1:]):
            if a <= f <= b:
                k = (f - a) / max(1e-6, b - a)
                d.line([(0, y), (w, y)], fill=tuple(round(ca[i] + (cb[i] - ca[i]) * k) for i in range(3)))
                break
    return im


def word(text, lw, lh, t, gap, body, xcol, xgrow=0.0, shear=0.22):
    """A word, large: (picture, mask).  Its X is xgrow taller each way, a
    little heavier, and in its own colours."""
    pad = round(lh * (0.5 + xgrow))
    w = sum(lw + gap for _ in text) + 2 * pad
    h = lh + 2 * pad
    pic = Image.new("RGB", (w, h))
    mask = Image.new("L", (w, h))
    x = pad
    for c in text:
        if c == "X":
            g = round(lh * xgrow)
            gw, gh = lw + g, lh + 2 * g
            m = glyph(c, gw, gh, round(t * 1.15))
            pic.paste(gradient(gw, gh, xcol), (x - g // 2, pad - g), m)
            mask.paste(255, (x - g // 2, pad - g), m)
        else:
            m = glyph(c, lw, lh, t)
            pic.paste(gradient(lw, lh, body), (x, pad), m)
            mask.paste(255, (x, pad), m)
        x += lw + gap
    tf = (1, shear, -shear * h / 2, 0, 1, 0)             # the top to the right
    pic = pic.transform((w, h), Image.AFFINE, tf, Image.BICUBIC)
    mask = mask.transform((w, h), Image.AFFINE, tf, Image.BICUBIC)
    box = mask.getbbox()
    return pic.crop(box), mask.crop(box)


def finish(pic, mask, width, colours):
    """Shrunk to `width' pixels across, outline included, in a few colours."""
    w = width - 2
    h = max(1, round(pic.height * w / pic.width))
    pic = pic.resize((w, h), Image.LANCZOS)
    mask = mask.resize((w, h), Image.LANCZOS).point(lambda v: 255 if v >= 120 else 0)
    out = Image.new("RGBA", (w + 2, h + 2))
    big = Image.new("L", (w + 2, h + 2))
    big.paste(mask, (1, 1))
    out.paste(EDGE + (255,), (0, 0), big.filter(ImageFilter.MaxFilter(3)))
    solid = Image.new("RGB", pic.size, (128, 128, 128))
    solid.paste(pic, (0, 0), mask)
    q = solid.quantize(colours, method=Image.MAXCOVERAGE, dither=Image.NONE).convert("RGB")
    out.paste(q, (1, 1), mask)
    return out


def extrude(lg, col, n=2):
    """A solid edge down and to the right."""
    out = Image.new("RGBA", (lg.width + n, lg.height + n))
    a = lg.getchannel("A")
    for i in range(n, 0, -1):
        out.paste(col + (255,), (i, i), a)
    out.paste(lg, (0, 0), lg)
    return out


def wings(lg, col):
    """Speed lines either side."""
    w, h = lg.size
    out = Image.new("RGBA", (w + 44, h))
    out.paste(lg, (22, 0), lg)
    d = ImageDraw.Draw(out)
    for i, y in enumerate(range(2, h - 2, 3)):
        n = 18 - 4 * abs(i - (h // 6))
        if n > 2:
            d.line([(20 - n, y), (18, y)], fill=col + (255,))
            d.line([(w + 25, y), (w + 23 + n, y)], fill=col + (255,))
    return out


def reduce(im, n):
    """The picture in at most n colours: the two closest are made one (the
    one on more pixels) until few enough are left."""
    px = im.load()
    count = {}
    for y in range(im.height):
        for x in range(im.width):
            if px[x, y][3]:
                count[px[x, y][:3]] = count.get(px[x, y][:3], 0) + 1
    to = {}
    cols = sorted(count)
    while len(cols) > n:
        best = None
        for i, a in enumerate(cols):
            for b in cols[i + 1:]:
                d = 3 * (a[0] - b[0]) ** 2 + 4 * (a[1] - b[1]) ** 2 + 2 * (a[2] - b[2]) ** 2
                if best is None or d < best[0]:
                    best = (d, a, b)
        _, a, b = best
        keep, drop = (a, b) if count[a] >= count[b] else (b, a)
        count[keep] += count[drop]
        to[drop] = keep
        cols.remove(drop)
    for y in range(im.height):
        for x in range(im.width):
            c = px[x, y]
            if c[3]:
                c = c[:3]
                while c in to:
                    c = to[c]
                px[x, y] = c + (255,)
            else:
                px[x, y] = (0, 0, 0, 0)
    return len(cols)


def logo():
    p, m = word("SKY", 9 * S, 11 * S, 2 * S, 3 * S, PLAIN, PLAIN)
    sky = wings(finish(p, m, round(p.width / S) + 2, 9), LINES)
    p, m = word("RAXOR", 16 * S, 20 * S, 5 * S, 3 * S, STEEL, RED, xgrow=0.2)
    raxor = extrude(finish(p, m, 126, 15), DEPTH)
    out = Image.new("RGBA", (128, 64))
    y = (64 - sky.height - 1 - raxor.height) // 2
    out.paste(sky, ((128 - sky.width) // 2, y), sky)
    out.paste(raxor, ((128 - raxor.width) // 2, y + sky.height + 1), raxor)
    n = reduce(out, 15)
    return out, n, sky.height + 1 + raxor.height


if __name__ == "__main__":
    path = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "demos" / "art" / "shooter_logo.png"
    im, n, h = logo()
    im.save(path)
    print(f"wrote {path}: 128x64, the title {h} lines high, {n} colours")
