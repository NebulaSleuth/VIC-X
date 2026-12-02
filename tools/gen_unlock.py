#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""gen_unlock - the unlock demo's picture, palettes, sparks and tables.

  gen_unlock.py BUILDDIR

Draws a 384x272 synthwave scene (the whole visible PAL frame) straight
into palette indices, so that the palette can animate it:

  0-15     VIC-II colours (the demo shows them through CTRL bit 3)
  16-95    sky, one entry per two rows (rows 0-159)
  96-135   the sun, by row
  136-139  stars
  140-143  mountains and their rims
  144-191  the floor: 6 distance bands x 8 phases.  A row's phase is its
           distance from the horizon in grid steps (mod 8); lighting one
           phase per band draws the horizontal grid lines, and moving the
           lit phase moves the lines toward the viewer (palette cycling)
  192-197  the floor's converging lines, by distance band
  198-199  the horizon glow
  200-227  the logo's face, one entry per two rows (rows 28-83)
  228-255  its outline and shadow, the same rows

The logo is drawn into the picture from the start, but entry 200 + k and
228 + k begin as the sky colour of the same two rows (entry 30 + k): it
cannot be seen until the palette reveals it.

Writes into BUILDDIR:
  unlock.pix          384 x 272 bytes
  unlock.fades        16 levels x entries 16-255 (R, G, B, 0): black to full
  unlock_reveal.bin   32 frames x entries 200-255: the logo appearing
  unlock_shim.bin     64 frames x entries 200-227: a highlight sweeping down it
  unlock_sparks.spr   8 sprite patterns, 8x8, 8-bit: 2 colours x 4 sizes
  unlock_preview.png  the finished picture, logo shown, for looking at
  unlock/tables.inc   window growth, spark launches, grid colours
"""

import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pngio  # noqa: E402

W, H = 384, 272
HZ = 160                    # first floor row
SUN_X, SUN_Y, SUN_R = 192, 158, 60
LOGO_Y0 = 28                # first logo row (even: the bands match the sky's)
LOGO_BANDS = 28
EDGE_STEPS = 48             # frames the window takes to grow
SPARKS = 128


def lerp(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def ramp(stops, t):
    for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
        if t <= p1:
            return lerp(c0, c1, (t - p0) / (p1 - p0) if p1 > p0 else 0)
    return stops[-1][1]


def clamp8(c):
    return tuple(max(0, min(255, int(round(v)))) for v in c)


SKY = [(0.0, (4, 3, 20)), (0.35, (22, 10, 62)), (0.62, (78, 20, 106)),
       (0.82, (176, 46, 112)), (0.94, (240, 96, 96)), (1.0, (255, 150, 84))]
SUN = [(0.0, (255, 240, 128)), (0.45, (255, 160, 80)), (1.0, (250, 54, 128))]
LINE = [(0.0, (90, 24, 110)), (1.0, (255, 64, 214))]        # far to near
FLOOR = [(0.0, (46, 12, 66)), (1.0, (10, 3, 26))]
CHROME = [(0.0, (34, 46, 132)), (0.30, (110, 176, 255)), (0.48, (250, 252, 255)),
          (0.50, (78, 22, 78)), (0.75, (232, 96, 124)), (1.0, (255, 214, 130))]
SHADOW = (10, 4, 28)


def palette():
    pal = [(0, 0, 0)] * 256
    for e in range(80):
        pal[16 + e] = ramp(SKY, (e * 2 + 1) / 160)
    for e in range(40):
        pal[96 + e] = ramp(SUN, e / 39)
    for i, v in enumerate((110, 160, 210, 255)):
        pal[136 + i] = (v, v, min(255, v + 30))
    pal[140] = (44, 14, 66)                  # far mountains
    pal[141] = (20, 6, 38)                   # near mountains
    pal[142] = (170, 60, 150)                # far rim
    pal[143] = (96, 30, 110)                 # near rim
    for f in range(6):
        for p in range(8):
            pal[144 + f * 8 + p] = grid_colour(f, p == 0)
        pal[192 + f] = ramp(LINE, f / 5)
    pal[198] = (255, 150, 210)
    pal[199] = (210, 76, 168)
    for k in range(LOGO_BANDS):              # hidden: the sky behind them
        pal[200 + k] = pal[16 + LOGO_Y0 // 2 + k]
        pal[228 + k] = pal[16 + LOGO_Y0 // 2 + k]
    return pal


# Floor rows are banded by distance.  A row's phase is int(GRID_K / d) mod
# 8, so one row spans GRID_K / d**2 phases: near the viewer less than one,
# and the lines are sharp; far off several, and a row's phase stands for a
# stretch of floor where lines come and go, so it would flicker as the lit
# phase moves.  The bands start where a row spans about 2.1, 1.4, 1.0, 0.7
# and 0.5 phases, and the lines fade out toward the far ones: the far floor
# is haze with only the converging lines, which never move.
GRID_K = 2600
BAND_D = [36, 44, 51, 60, 72]               # first row (d) of bands 1-5
BAND_LINE = [0.0, 0.12, 0.3, 0.55, 0.8, 1.0]


def band(d):
    return sum(d >= b for b in BAND_D)


def grid_colour(f, lit):
    floor = ramp(FLOOR, f / 5)
    return lerp(floor, ramp(LINE, f / 5), BAND_LINE[f]) if lit else floor


def logo_final(k):
    return ramp(CHROME, k / (LOGO_BANDS - 1))


# --- the logo: "VIC-X" in thick strokes, slanted ----------------------------

def logo_strokes():
    top, bot = 37, 73                       # stroke centre lines (radius 6)
    mid = (top + bot) / 2
    segs = []
    x = 0

    def seg(a, b):
        segs.append((a, b))

    # V
    seg((x, top), (x + 22, bot)); seg((x + 22, bot), (x + 44, top)); x += 44 + 16
    # I
    seg((x, top), (x, bot)); x += 16
    # C: an arc open to the right
    cx, rx, ry = x + 22, 22, (bot - top) / 2
    pts = [(cx + rx * math.cos(math.radians(a)), mid - ry * math.sin(math.radians(a)))
           for a in range(42, 319, 12)]
    for a, b in zip(pts, pts[1:]):
        seg(a, b)
    x += 44 + 16
    # -
    seg((x, mid), (x + 24, mid)); x += 24 + 16
    # X
    seg((x, top), (x + 44, bot)); seg((x + 44, top), (x, bot)); x += 44
    off = SUN_X - x / 2
    return [((a[0] + off, a[1]), (b[0] + off, b[1])) for a, b in segs], mid


def seg_dist(p, a, b):
    ax, ay = a
    bx, by = b
    dx, dy = bx - ax, by - ay
    t = ((p[0] - ax) * dx + (p[1] - ay) * dy) / (dx * dx + dy * dy or 1)
    t = max(0.0, min(1.0, t))
    return math.hypot(p[0] - ax - t * dx, p[1] - ay - t * dy)


def logo_masks():
    """(face, edge): sets of (x, y).  The edge is a 2-pixel outline plus a
    shadow 4 pixels down and right."""
    segs, mid = logo_strokes()
    R = 6.0
    slant = 0.24

    def dist(x, y):
        ux = x - (mid - y) * slant          # undo the slant
        return min(seg_dist((ux, y), a, b) for a, b in segs)

    face, ring = set(), set()
    for y in range(LOGO_Y0, LOGO_Y0 + 2 * LOGO_BANDS):
        for x in range(60, 330):
            d = dist(x + 0.5, y + 0.5)
            if d <= R:
                face.add((x, y))
            elif d <= R + 2.0:
                ring.add((x, y))
    edge = set(ring)
    for (x, y) in face:
        for s in range(1, 5):
            q = (x + s, y + s)
            if q not in face and q[1] < LOGO_Y0 + 2 * LOGO_BANDS:
                edge.add(q)
    return face, edge - face


# --- the picture --------------------------------------------------------

def mountain_heights(seed, base, amp, calm):
    rnd = random.Random(seed)
    terms = [(rnd.uniform(0.01, 0.05), rnd.uniform(0, 6.3), rnd.uniform(0.4, 1.0)) for _ in range(5)]
    out = []
    for x in range(W):
        v = sum(a * math.sin(f * x + p) for f, p, a in terms) / 2.5
        v = abs(v) * 0.7 + 0.3 * (0.5 + 0.5 * math.sin(x * 0.11 + seed))
        d = abs(x - SUN_X)
        k = min(1.0, max(0.0, (d - calm) / 70))      # low in front of the sun
        out.append(int(base * k + amp * v * k))
    return out


def picture():
    pix = bytearray(W * H)
    rnd = random.Random(64)
    for y in range(HZ):                              # sky
        pix[y * W:(y + 1) * W] = bytes([16 + y // 2]) * W
    for _ in range(170):                             # stars, away from the sun
        x, y = rnd.randrange(W), int(rnd.random() ** 1.6 * 118)
        if math.hypot(x - SUN_X, y - SUN_Y) < SUN_R + 14:
            continue
        b = rnd.choice((0, 0, 0, 1, 1, 2, 3))
        pix[y * W + x] = 136 + b
        if b == 3 and 0 < x < W - 1 and 0 < y < H - 1:
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                pix[(y + dy) * W + x + dx] = 136
    gaps = [(126, 1), (133, 2), (140, 2), (146, 3), (151, 3), (155, 4)]
    top = SUN_Y - SUN_R
    for y in range(max(0, top), HZ):                 # the sun, striped low down
        if any(g <= y < g + n for g, n in gaps):
            continue
        hw = math.sqrt(max(0, SUN_R ** 2 - (y + 0.5 - SUN_Y) ** 2))
        e = 96 + min(39, (y - top) * 40 // (HZ - top))
        for x in range(int(SUN_X - hw + 0.5), int(SUN_X + hw + 0.5)):
            pix[y * W + x] = e
    far = mountain_heights(3, 10, 30, 64)
    near = mountain_heights(11, 2, 16, 96)
    for x in range(W):
        for hts, body, rim in ((far, 140, 142), (near, 141, 143)):
            h = hts[x]
            for y in range(HZ - h, HZ):
                pix[y * W + x] = rim if y == HZ - h else body
    for y in range(HZ, H):                           # the floor
        d = y - HZ + 1
        f = band(d)
        p = int(GRID_K / d) % 8
        e = 198 if d == 1 else 199 if d == 2 else 144 + f * 8 + p
        pix[y * W:(y + 1) * W] = bytes([e]) * W
        if d <= 2:
            continue
        for n in range(-16, 17):                     # converging lines
            x = SUN_X + n * 36 * d / (H - HZ)
            w = 1 if d < 60 else 2
            for xx in range(int(x), int(x) + w):
                if 0 <= xx < W:
                    pix[y * W + xx] = 192 + f
    face, edge = logo_masks()
    for (x, y) in edge:
        pix[y * W + x] = 228 + (y - LOGO_Y0) // 2
    for (x, y) in face:
        pix[y * W + x] = 200 + (y - LOGO_Y0) // 2
    return pix


# --- palettes and patterns -----------------------------------------------

def entries(cols):
    return b"".join(bytes(clamp8(c)) + b"\0" for c in cols)


def fades(pal):
    out = bytearray()
    for lv in range(16):
        t = (lv + 1) / 16
        out += entries([tuple(v * t for v in pal[e]) for e in range(16, 256)])
    return out


def reveal(pal):
    out = bytearray()
    for j in range(32):
        face, edge = [], []
        for k in range(LOGO_BANDS):
            sky = pal[16 + LOGO_Y0 // 2 + k]
            p = max(0.0, min(1.0, (j - k * 0.6) / 12))
            e = p * p * (3 - 2 * p)
            fl = 0.75 * math.sin(math.pi * p)
            c = lerp(sky, logo_final(k), e)
            face.append(lerp(c, (255, 255, 255), fl))
            edge.append(lerp(sky, SHADOW, e))
        out += entries(face + edge)
    return out


def shimmer():
    out = bytearray()
    for j in range(64):
        pos = -6 + j * (LOGO_BANDS + 12) / 40 if j < 40 else -99
        cols = []
        for k in range(LOGO_BANDS):
            boost = max(0.0, 1 - abs(k - pos) / 3) * 0.8
            cols.append(lerp(logo_final(k), (255, 255, 255), boost))
        out += entries(cols)
    return out


SPARK_COLS = [(139, 98, 112, 130), (139, 196, 197, 195)]    # warm, pink: centre, ring, outer, dot


def sparks():
    out = bytearray()
    for centre, ring, outer, dot in SPARK_COLS:
        for stage, (r1, r2) in enumerate(((1.2, 2.4), (0.9, 1.9), (0.0, 1.3), (0.0, 0.8))):
            for y in range(8):
                for x in range(8):
                    d = math.hypot(x - 3.5, y - 3.5)
                    if stage == 3:
                        v = dot if d < r2 else 0
                    elif d < r1:
                        v = centre
                    elif d < r2:
                        v = ring
                    elif d < r2 + 1.0 and stage == 0:
                        v = outer
                    else:
                        v = 0
                    out.append(v)
    return out


# --- tables for the program ----------------------------------------------

def byte_rows(name, vals, comment=""):
    lines = [f"{name}:{'  ; ' + comment if comment else ''}"]
    for i in range(0, len(vals), 16):
        lines.append("        .byte " + ", ".join(f"${v & 0xFF:02X}" for v in vals[i:i + 16]))
    return lines


def tables(pal):
    lines = ["; tables.inc - generated by tools/gen_unlock.py for the unlock demo", ""]
    lines.append(f"EDGE_STEPS = {EDGE_STEPS}")
    lines.append(f"SPARKS     = {SPARKS}")
    lines.append(f"LOGO_BANDS = {LOGO_BANDS}")
    # the window grows with an ease-out: left/right to 32, top to T, bottom
    # to B; the bitmap base keeps the picture still: (35 - top in force) *
    # 384 + 32 - left.  Top and bottom are latched a frame later than left
    # and right, so the base of step i uses the top of step i - 1.
    ease = [1 - (1 - (i + 1) / EDGE_STEPS) ** 3 for i in range(EDGE_STEPS)]
    ease.append(1.0)                                   # step EDGE_STEPS: settled
    for sysname, tmax, bmax in (("pal", 35, 37), ("ntsc", 12, 12)):
        L = [round(32 * e) for e in ease]
        T = [round(tmax * e) for e in ease]
        B = [round(bmax * e) for e in ease]
        base = [(35 - (T[i - 1] if i else 0)) * 384 + 32 - L[i] for i in range(len(ease))]
        lines += byte_rows(f"edge_t_{sysname}", T)
        lines += byte_rows(f"edge_b_{sysname}", B)
        lines += byte_rows(f"edge_base0_{sysname}", [b & 255 for b in base])
        lines += byte_rows(f"edge_base1_{sysname}", [(b >> 8) & 255 for b in base])
        lines += byte_rows(f"edge_base2_{sysname}", [b >> 16 for b in base])
    lines += byte_rows("edge_l", [round(32 * e) for e in ease])
    # sparks: launch velocities (8.8, signed), colour (pattern offset), offsets
    rnd = random.Random(1982)
    vxf, vxl, vxh, vyf, vyl, var, dx, dy = ([] for _ in range(8))
    for i in range(SPARKS):
        a = rnd.uniform(0, 2 * math.pi)
        s = rnd.uniform(0.5, 3.0) * (1 if i % 3 else 1.25)
        vx = round(256 * s * math.cos(a))
        vy = round(256 * (s * math.sin(a) - 0.9))
        vxf.append(vx & 255)
        vxl.append((vx >> 8) & 255)
        vxh.append(0xFF if vx < 0 else 0)
        vyf.append(vy & 255)
        vyl.append((vy >> 8) & 255)
        var.append(8 if i // 4 % 4 == 0 else 0)      # a quarter pink, in every class
        dx.append(round(6 * math.cos(a)) & 255)
        dy.append(round(6 * math.sin(a)) & 255)
    for n, v in (("sp_vxf", vxf), ("sp_vxl", vxl), ("sp_vxh", vxh), ("sp_vyf", vyf),
                 ("sp_vyl", vyl), ("sp_var", var), ("sp_dx", dx), ("sp_dy", dy)):
        lines += byte_rows(n, v)
    # the floor's grid colours: line and floor for each distance band
    lines.append("grid_line:                      ; R G B per band, far to near")
    for f in range(6):
        lines.append("        .byte " + ", ".join(str(v) for v in clamp8(grid_colour(f, True))))
    lines.append("grid_floor:")
    for f in range(6):
        lines.append("        .byte " + ", ".join(str(v) for v in clamp8(grid_colour(f, False))))
    return lines


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "."
    pal = palette()
    pix = picture()
    with open(os.path.join(out, "unlock.pix"), "wb") as f:
        f.write(pix)
    with open(os.path.join(out, "unlock.fades"), "wb") as f:
        f.write(fades(pal))
    with open(os.path.join(out, "unlock_reveal.bin"), "wb") as f:
        f.write(reveal(pal))
    with open(os.path.join(out, "unlock_shim.bin"), "wb") as f:
        f.write(shimmer())
    with open(os.path.join(out, "unlock_sparks.spr"), "wb") as f:
        f.write(sparks())
    show = list(pal)                                  # the preview: logo shown
    for k in range(LOGO_BANDS):
        show[200 + k] = logo_final(k)
        show[228 + k] = SHADOW
    rows = [[clamp8(show[pix[y * W + x]]) + (255,) for x in range(W)] for y in range(H)]
    pngio.write(os.path.join(out, "unlock_preview.png"), W, H, rows)
    os.makedirs(os.path.join(out, "unlock"), exist_ok=True)
    with open(os.path.join(out, "unlock", "tables.inc"), "w", newline="\n") as f:
        f.write("\n".join(tables(pal)) + "\n")
    print(f"unlock: {len(set(pix))} colours used")


if __name__ == "__main__":
    main()
