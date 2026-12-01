#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""gen_shooter - draw the shooter demo's artwork as PNGs (no outside assets).

  gen_shooter.py OUTDIR

Everything is drawn here from shapes and noise, with a fixed seed, so every
run writes the same pictures:

  shooter_ground1-4.png  512x4096 each, a whole level from above: low
                      ground at the bottom rising to highlands and a metal
                      deck at the top.  Put together from 32x32 blocks
                      (four 16x16 tiles each), so png2vicx finds about 200
                      different tiles.  The four levels differ in their
                      layout (a seed each) and their colours: islands in a
                      blue sea, ice, a desert, and rock in a lake of lava
  shooter_clouds.png  512x512, a few clouds on transparent, seamless both
                      ways, in 15 colours (one 4-bit palette bank)
  shooter_spr32.png   eleven 32x32 frames: the ship level and banking, two
                      enemies, five explosion frames, the second player's
                      ship level and banking
  shooter_spr16.png   three 16x16 frames: a small enemy (two frames), the
                      ship's shot
  shooter_spr8.png    four 8x8 frames: enemy bullets, two colours, two sizes
  shooter_boss.png    64x64: the left half of the end-of-level enemy (the
                      demo draws it again mirrored for the right half)
  shooter_panel.png   two 64x64 pieces of the menu's 192x128 framed panel:
                      its top left corner and the middle of its top (the
                      demo mirrors them for the other four pieces)
"""

import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pngio  # noqa: E402
from gen_art import lerp, ramp  # noqa: E402

CLEAR = (0, 0, 0, 0)
BLOCK = 32                      # ground block, pixels
COLS, ROWS = 16, 128            # the level in blocks: 512 x 4096 pixels
DECK_ROWS = 11                  # block rows of metal deck at the top


def clamp(v, lo=0.0, hi=1.0):
    return lo if v < lo else hi if v > hi else v


def smooth(t):
    return t * t * (3 - 2 * t)


class Noise:
    """Value noise on a square lattice of `cell' pixels, `period' pixels
    across; it repeats with that period both ways."""

    def __init__(self, seed, period, cell):
        r = random.Random(seed)
        self.n = period // cell
        self.cell = cell
        self.g = [[r.random() for _ in range(self.n)] for _ in range(self.n)]

    def __call__(self, x, y):
        fx, fy = x / self.cell, y / self.cell
        ix, iy = math.floor(fx), math.floor(fy)
        tx, ty = smooth(fx - ix), smooth(fy - iy)
        g, n = self.g, self.n
        a, b = g[iy % n][ix % n], g[iy % n][(ix + 1) % n]
        c, d = g[(iy + 1) % n][ix % n], g[(iy + 1) % n][(ix + 1) % n]
        return (a + (b - a) * tx) * (1 - ty) + (c + (d - c) * tx) * ty


def speck(x, y, seed):
    """A hash of a pixel, 0-1, repeating every 32 pixels."""
    h = ((x % BLOCK) * 73856093) ^ ((y % BLOCK) * 19349663) ^ (seed * 83492791)
    h = (h ^ (h >> 13)) * 1274126177 & 0xFFFFFFFF
    return ((h ^ (h >> 16)) & 0xFFFF) / 65535.0


# ---------------------------------------------------------------- the ground

METAL = ramp([(0, (22, 26, 40)), (0.5, (78, 90, 112)), (1, (196, 206, 220))], 14)
LAMP_RED, LAMP_AMBER, LAMP_GREEN = (255, 84, 60), (255, 208, 76), (84, 250, 190)


def theme(seed, low, shore, mid, high):
    """A level: the seed of its layout and the colours of its four classes of
    ground, lowest first (the code calls them water, sand, grass and rock,
    after the first level)."""
    return dict(seed=seed, ramps=[ramp([(0, low[0]), (0.45, low[1]), (0.8, low[2]), (1, low[3])], 20),
                                  ramp([(0, shore[0]), (0.6, shore[1]), (1, shore[2])], 12),
                                  ramp([(0, mid[0]), (0.5, mid[1]), (1, mid[2])], 16),
                                  ramp([(0, high[0]), (0.5, high[1]), (1, high[2])], 16), METAL])


THEMES = [
    theme(4242,                                         # islands in a blue sea
          ((10, 28, 92), (22, 78, 160), (70, 170, 205), (215, 245, 250)),
          ((140, 108, 66), (214, 186, 128), (246, 232, 184)),
          ((18, 62, 30), (52, 128, 50), (150, 204, 92)),
          ((38, 34, 44), (112, 102, 100), (206, 198, 186))),
    theme(1717,                                         # ice: dark water, snow, tundra, blue rock
          ((6, 34, 58), (18, 96, 126), (112, 196, 216), (240, 250, 255)),
          ((150, 172, 204), (224, 234, 246), (255, 255, 255)),
          ((40, 72, 82), (92, 132, 138), (174, 204, 194)),
          ((30, 36, 58), (92, 102, 134), (192, 202, 228))),
    theme(9001,                                         # desert: a green river, dunes, red earth, mesas
          ((34, 56, 40), (62, 108, 78), (128, 172, 120), (224, 238, 204)),
          ((152, 92, 40), (226, 162, 82), (250, 216, 152)),
          ((92, 40, 30), (162, 82, 52), (216, 142, 92)),
          ((50, 24, 24), (122, 70, 60), (216, 172, 142))),
    theme(666,                                          # lava, ash, scorched ground, basalt
          ((120, 18, 0), (222, 70, 10), (255, 172, 40), (255, 250, 204)),
          ((40, 38, 42), (86, 80, 84), (142, 134, 134)),
          ((30, 22, 28), (72, 50, 52), (122, 96, 90)),
          ((14, 12, 20), (54, 48, 62), (122, 112, 130))),
]
RAMPS = list(THEMES[0]["ramps"])        # the level being drawn

N8 = [Noise(11 + k, BLOCK, 8) for k in range(5)]        # per class, period 32
N4 = [Noise(31 + k, BLOCK, 4) for k in range(5)]
NB = Noise(77, BLOCK, 8)                                # wobble of the borders
NG = Noise(78, BLOCK, 4)                                # glints, cracks


def shade(cls, t):
    r = RAMPS[cls]
    return r[int(clamp(t) * (len(r) - 1) + 0.5)]


def texture(cls, x, y):
    """Brightness 0-1 of class `cls' at a pixel; repeats every 32 pixels."""
    a, b = N8[cls](x, y), N4[cls](x, y)
    if cls == 0:                                        # water: swell and glints
        t = 0.16 + 0.26 * a + 0.12 * b
        if NG(x + 5, y * 2) > 0.80:
            t += 0.16
        return t
    if cls == 1:                                        # sand: grains
        return 0.52 + 0.30 * (a - 0.5) + 0.16 * (speck(x, y, 1) - 0.5)
    if cls == 2:                                        # grass: tufts
        return 0.44 + 0.36 * (a - 0.5) + 0.24 * (b - 0.5) + 0.10 * (speck(x, y, 2) - 0.5)
    if cls == 3:                                        # rock: mottled, cracked
        t = 0.50 + 0.44 * (a - 0.5) + 0.34 * (b - 0.5)
        if abs(NG(x, y) - 0.5) < 0.035:
            t -= 0.26
        return t
    u, v = x % 16, y % 16                               # metal: 16-pixel plates
    if u == 0 or v == 0:
        return 0.10
    if u == 1 or v == 1:
        return 0.62
    if (u in (4, 12)) and (v in (4, 12)):
        return 0.20                                     # rivets
    return 0.40 + 0.10 * (a - 0.5) + 0.05 * (speck(x, y, 4) - 0.5)


def border(mask, x, y):
    """How far a pixel of a block is into the upper class, 0-1: the four
    corners (bit 0 top left, 1 top right, 2 bottom left, 3 bottom right)
    interpolated, plus a wobble that is the same in every block, so the
    0.5 line meets the next block's."""
    u, v = (x + 0.5) / BLOCK, (y + 0.5) / BLOCK
    c = [(mask >> k) & 1 for k in range(4)]
    f = (c[0] * (1 - u) + c[1] * u) * (1 - v) + (c[2] * (1 - u) + c[3] * u) * v
    return f + 0.26 * (NB(x, y) - 0.5)


def mixed_block(lo, mask):
    """A block with class `lo' and class lo + 1 where the corners in `mask'
    are set."""
    hi = lo + 1
    rows = []
    for y in range(BLOCK):
        row = []
        for x in range(BLOCK):
            f = border(mask, x, y)
            # light from the top left: positive where the upper class rises
            # toward the bottom right
            g = (border(mask, x + 1, y) - border(mask, x - 1, y)
                 + border(mask, x, y + 1) - border(mask, x, y - 1))
            if f < 0.5:
                t = texture(lo, x, y)
                k = clamp(f / 0.5)                      # 1 at the border
                if lo == 0:                             # shallows, then foam
                    t += 0.42 * k * k
                    if k > 0.90:
                        t = 0.86 + 0.14 * speck(x, y, 9)
                elif lo == 2 and g < 0 and k > 0.62:    # the rock's shadow
                    t -= 0.30
                elif lo == 1 and k > 0.9:
                    t -= 0.08
                row.append(shade(lo, t) + (255,))
            else:
                t = texture(hi, x, y)
                k = clamp((1 - f) / 0.5)
                if hi == 1 and k > 0.80:                # wet sand
                    t -= 0.24
                elif hi == 2 and k > 0.86:
                    t -= 0.16
                elif hi == 3 and k > 0.72:              # the cliff: lit or dark
                    t += 0.30 if g > 0 else -0.34
                row.append(shade(hi, t) + (255,))
        rows.append(row)
    return rows


def blob(rows, cx, cy, r, fn, squash=1.0):
    """Paint fn(d) (d = 0 centre to 1 edge) over a round patch."""
    for y in range(max(0, int(cy - r)), min(BLOCK, int(cy + r) + 2)):
        for x in range(max(0, int(cx - r)), min(BLOCK, int(cx + r) + 2)):
            d = math.hypot(x - cx, (y - cy) / squash) / r
            if d <= 1:
                c = fn(d, x, y)
                if c is not None:
                    rows[y][x] = c + (255,)


def pure_block(cls, variant):
    """A block of one class.  Variant 0 is plain; the others carry something
    in the middle (their edges stay plain, so they fit any neighbour)."""
    rows = [[shade(cls, texture(cls, x, y)) + (255,) for x in range(BLOCK)] for y in range(BLOCK)]
    r = random.Random(1000 + cls * 10 + variant)
    if variant == 0:
        return rows
    if cls == 0:
        if variant == 1:                                # a sand bar with foam
            blob(rows, 16, 16, 9, lambda d, x, y: shade(1, 0.6 + 0.2 * speck(x, y, 3)) if d < 0.62
                 else shade(0, 0.88 if d < 0.74 else 0.36 + 0.3 * (1 - d)), 0.7)
        elif variant == 2:                              # a deep trench
            blob(rows, 15, 17, 11, lambda d, x, y: shade(0, texture(0, x, y) - 0.14 * (1 - d)))
        else:                                           # breaking waves
            for k in range(3):
                cy = 8 + k * 8
                for x in range(6, 26):
                    yy = cy + int(1.5 * math.sin(x / 3.0 + k))
                    rows[yy][x] = shade(0, 0.82) + (255,)
                    rows[yy + 1][x] = shade(0, 0.5) + (255,)
    elif cls == 1:
        if variant == 1:                                # pebbles
            for _ in range(7):
                cx, cy = r.randint(6, 25), r.randint(6, 25)
                blob(rows, cx, cy, r.choice((1.2, 1.8, 2.2)),
                     lambda d, x, y: shade(3, 0.75 - 0.45 * d))
        elif variant == 2:                              # ripples
            for y in range(5, 27):
                for x in range(5, 27):
                    if (y + int(2 * math.sin(x / 4.0))) % 5 == 0:
                        rows[y][x] = shade(1, 0.30) + (255,)
        else:                                           # scrub
            for _ in range(5):
                cx, cy = r.randint(7, 24), r.randint(7, 24)
                blob(rows, cx, cy, 2.6, lambda d, x, y: shade(2, 0.7 - 0.5 * d))
    elif cls == 2:
        if variant == 1:                                # trees
            for _ in range(4):
                cx, cy = r.randint(8, 23), r.randint(8, 23)
                blob(rows, cx + 2, cy + 2, 4.5, lambda d, x, y: shade(2, 0.10))
                blob(rows, cx, cy, 4.5, lambda d, x, y: shade(2, 0.92 - 0.75 * d))
        elif variant == 2:                              # flowers
            for _ in range(12):
                x, y = r.randint(5, 26), r.randint(5, 26)
                rows[y][x] = r.choice((LAMP_AMBER, (246, 232, 184), LAMP_RED)) + (255,)
        else:                                           # a pond
            blob(rows, 16, 16, 9, lambda d, x, y: shade(2, 0.12) if d > 0.82
                 else shade(0, 0.62 - 0.4 * (1 - d)), 0.75)
    elif cls == 3:
        if variant == 1:                                # boulders
            for _ in range(4):
                cx, cy = r.randint(8, 23), r.randint(8, 23)
                blob(rows, cx + 2, cy + 2, 4, lambda d, x, y: shade(3, 0.08))
                blob(rows, cx, cy, 4, lambda d, x, y: shade(3, 0.95 - 0.6 * d))
        elif variant == 2:                              # a crater
            blob(rows, 16, 16, 10, lambda d, x, y: shade(3, 0.9 if 0.8 < d and x + y < 32
                 else 0.12 if 0.8 < d else 0.34 + 0.2 * d))
        else:                                           # snow
            blob(rows, 15, 15, 10, lambda d, x, y: shade(0, 1.0) if d < 0.7 + 0.2 * NG(x, y) else None, 0.8)
    else:
        if variant == 1:                                # a vent
            for y in range(6, 26):
                for x in range(6, 26):
                    rows[y][x] = shade(4, 0.06 if y % 4 < 2 else 0.5) + (255,)
        elif variant == 2:                              # lamps
            for (x, y, c) in ((8, 8, LAMP_RED), (24, 8, LAMP_AMBER), (8, 24, LAMP_AMBER), (24, 24, LAMP_RED)):
                blob(rows, x, y, 2.6, lambda d, xx, yy, c=c: c if d < 0.6 else shade(4, 0.05))
        else:                                           # a marked pad
            blob(rows, 15.5, 15.5, 13, lambda d, x, y: LAMP_GREEN if 0.80 < d < 0.92
                 else shade(4, 0.30 + 0.1 * speck(x, y, 5)) if d <= 0.80 else None)
    return rows


def deck_edge():
    """The row where the highlands end at the deck's wall: metal above."""
    rows = []
    for y in range(BLOCK):
        row = []
        for x in range(BLOCK):
            if y < 18:
                c = shade(4, texture(4, x, y))
            elif y < 22:
                c = shade(4, 0.86 if y == 18 else 0.22)       # the wall's lip and face
            elif y < 27:
                c = shade(3, texture(3, x, y) - 0.34)         # its shadow
            else:
                c = shade(3, texture(3, x, y))
            row.append(c + (255,))
        rows.append(row)
    return rows


def level_classes(seed):
    """The class (0 water to 3 rock) at each block corner, from noise that
    drifts from sea at the bottom to highlands at the top.  The field is
    smoothed until no block spans a whole class step, so each block holds
    one class or two neighbouring ones."""
    r = random.Random(seed)
    gw, gh = COLS // 4 + 3, ROWS // 4 + 3
    grid = [[r.random() for _ in range(gw)] for _ in range(gh)]
    stops = [(0.0, -0.25), (0.08, -0.1), (0.25, 0.75), (0.5, 1.6), (0.72, 2.3), (0.86, 3.6), (1.0, 3.6)]

    def bias(p):
        for (p0, b0), (p1, b1) in zip(stops, stops[1:]):
            if p0 <= p <= p1:
                return b0 + (b1 - b0) * (p - p0) / (p1 - p0)
        return stops[-1][1]

    v = []
    for j in range(ROWS + 1):
        row = []
        for i in range(COLS + 1):
            fx, fy = i / 4.0, j / 4.0
            ix, iy = int(fx), int(fy)
            tx, ty = smooth(fx - ix), smooth(fy - iy)
            n = ((grid[iy][ix] + (grid[iy][ix + 1] - grid[iy][ix]) * tx) * (1 - ty)
                 + (grid[iy + 1][ix] + (grid[iy + 1][ix + 1] - grid[iy + 1][ix]) * tx) * ty)
            row.append(bias(1 - j / ROWS) + 2.6 * (n - 0.5))
        v.append(row)
    for _ in range(40):
        worst = 0
        for j in range(ROWS):
            for i in range(COLS):
                q = (v[j][i], v[j][i + 1], v[j + 1][i], v[j + 1][i + 1])
                worst = max(worst, max(q) - min(q))
        if worst < 0.97:
            break
        nv = [row[:] for row in v]
        for j in range(ROWS + 1):
            for i in range(COLS + 1):
                acc = cnt = 0
                for dj in (-1, 0, 1):
                    for di in (-1, 0, 1):
                        if 0 <= j + dj <= ROWS and 0 <= i + di <= COLS:
                            w = 4 if (di, dj) == (0, 0) else 1
                            acc += w * v[j + dj][i + di]
                            cnt += w
                nv[j][i] = acc / cnt
        v = nv
    else:
        raise SystemExit("the level's heights did not settle")
    return [[int(clamp(round(x), 0, 3)) for x in row] for row in v]


def ground(level):
    RAMPS[:] = THEMES[level]["ramps"]
    cls = level_classes(THEMES[level]["seed"])
    for j in range(DECK_ROWS, DECK_ROWS + 3):           # rock under the deck's wall
        assert all(c == 3 for c in cls[j]), "the highlands do not reach the deck"
    cache = {}
    r = random.Random(99 + level)
    rows = []
    for by in range(ROWS):
        blocks = []
        for bx in range(COLS):
            if by < DECK_ROWS:
                pick = r.random()
                key = ("p", 4, 0 if pick < 0.74 else 1 if pick < 0.86 else 2 if pick < 0.95 else 3)
            elif by == DECK_ROWS:
                key = ("edge",)
            else:
                c = (cls[by][bx], cls[by][bx + 1], cls[by + 1][bx], cls[by + 1][bx + 1])
                lo = min(c)
                mask = sum(1 << k for k in range(4) if c[k] != lo)
                if mask:
                    key = ("m", lo, mask)
                else:
                    pick = r.random()
                    key = ("p", lo, 0 if pick < 0.76 else 1 if pick < 0.84 else 2 if pick < 0.92 else 3)
            if key not in cache:
                cache[key] = (deck_edge() if key[0] == "edge" else
                              mixed_block(key[1], key[2]) if key[0] == "m" else pure_block(key[1], key[2]))
            blocks.append(cache[key])
        for y in range(BLOCK):
            row = []
            for b in blocks:
                row += b[y]
            rows.append(row)
    print(f"  ground {level + 1}: {len(cache)} different blocks")
    return rows


# ---------------------------------------------------------------- the clouds

CLOUD = ramp([(0, (96, 112, 150)), (0.5, (176, 190, 216)), (1, (255, 255, 255))], 15)


def clouds(size=512):
    """A few clouds, each a clump of discs, lit from the top left; the edge
    is a checkerboard, so the ground shows through it.  Seamless."""
    r = random.Random(7)
    discs = []
    for (cx, cy, n, spread) in ((90, 70, 7, 30), (330, 150, 8, 34), (200, 300, 6, 26),
                                (440, 380, 7, 30), (60, 440, 5, 22)):
        for _ in range(n):
            discs.append((cx + r.uniform(-spread, spread), cy + r.uniform(-spread * 0.45, spread * 0.45),
                          r.uniform(11, 20)))

    def dens(x, y):
        d = 0.0
        for (cx, cy, rad) in discs:
            dx = (x - cx + size / 2) % size - size / 2
            dy = (y - cy + size / 2) % size - size / 2
            q = 1 - (dx * dx + dy * dy) / (rad * rad)
            if q > 0:
                d += q
        return d

    rows = []
    for y in range(size):
        row = []
        for x in range(size):
            d = dens(x, y)
            if d < 0.16 or (d < 0.34 and (x + y) & 1):
                row.append(CLEAR)
                continue
            lit = dens(x - 3, y - 3) - dens(x + 3, y + 3)     # thicker toward the light?
            t = 0.62 + 0.20 * min(1.0, d) - 0.55 * lit
            row.append(CLOUD[int(clamp(t) * 14 + 0.5)] + (255,))
        rows.append(row)
    return rows


# ---------------------------------------------------------------- sprites

class Canvas:
    """A sprite drawn at four samples a pixel each way, then averaged; a
    pixel is opaque when half of it is covered.  Edge pixels are darkened,
    which keeps a sprite readable over any ground."""

    SS = 4

    def __init__(self, w, h):
        self.w, self.h = w, h
        n = w * h * self.SS * self.SS
        self.px = [None] * n

    def paint(self, inside, colour):
        """inside(x, y) -> bool and colour(x, y) -> rgb, in pixel units."""
        ss = self.SS
        for sy in range(self.h * ss):
            y = (sy + 0.5) / ss
            for sx in range(self.w * ss):
                x = (sx + 0.5) / ss
                if inside(x, y):
                    self.px[sy * self.w * ss + sx] = colour(x, y)

    def rows(self, outline=0.5):
        ss = self.SS
        out = []
        for y in range(self.h):
            row = []
            for x in range(self.w):
                acc, n = [0, 0, 0], 0
                for j in range(ss):
                    for i in range(ss):
                        c = self.px[(y * ss + j) * self.w * ss + x * ss + i]
                        if c is not None:
                            n += 1
                            acc = [acc[k] + c[k] for k in range(3)]
                row.append(tuple(int(a / n) for a in acc) + (255,) if n * 2 >= ss * ss else CLEAR)
            out.append(row)
        if outline:
            src = [r[:] for r in out]
            for y in range(self.h):
                for x in range(self.w):
                    if src[y][x][3] and any(
                            not (0 <= x + dx < self.w and 0 <= y + dy < self.h) or not src[y + dy][x + dx][3]
                            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                        out[y][x] = tuple(int(v * outline) for v in src[y][x][:3]) + (255,)
        return out


def mix(c, k):
    """A colour brightened (k > 1) or darkened."""
    return tuple(int(clamp(v * k, 0, 255)) for v in c)


SHIP_COLOURS = [                        # wings (front, back), fins, canopy (top, bottom)
    ((36, 170, 176), (14, 84, 116), (24, 110, 140), (150, 246, 255), (16, 96, 190)),
    ((240, 120, 44), (140, 36, 24), (170, 60, 30), (236, 255, 170), (70, 150, 40)),
]


def ship(bank=False, player=0):
    """A player's ship, nose up: a slim hull, swept wings with a forward
    prong each, a canopy and two engine flames.  Banking squeezes the left
    side more than the right.  The second player's has red wings."""
    cv = Canvas(32, 32)
    wing_a, wing_b, fin, can_a, can_b = SHIP_COLOURS[player]

    def u_of(x):                                        # distance from the centre line, unbanked
        d = x - 16
        if bank:
            d = d / (0.62 if d < 0 else 0.88)
        return d

    def hull_light(x, y):
        return 1.08 - 0.022 * (x - 10) - 0.008 * y

    cv.paint(lambda x, y: 11.5 <= y <= 25 and abs(u_of(x)) <= 3 + (y - 11.5) * 0.86 and
             abs(u_of(x)) <= 14.6 and (y >= 14 + abs(u_of(x)) * 0.50),
             lambda x, y: mix(lerp(wing_a, wing_b, clamp((y - 12) / 13)), hull_light(x, y)))
    cv.paint(lambda x, y: 10.4 <= abs(u_of(x)) <= 12.6 and 9 <= y <= 24,
             lambda x, y: (232, 244, 250) if y < 11 else mix((70, 82, 104), hull_light(x, y)))
    cv.paint(lambda x, y: 4 <= abs(u_of(x)) <= 9.5 and abs(y - (17.2 + abs(u_of(x)) * 0.55)) < 0.8,
             lambda x, y: (236, 246, 250))
    cv.paint(lambda x, y: 23.5 <= y <= 29.5 and 1.5 <= abs(u_of(x)) <= 6.2 - (29.5 - y) * 0.1
             and abs(u_of(x)) <= 1.5 + (y - 22.5) * 0.9,
             lambda x, y: mix(fin, hull_light(x, y)))
    cv.paint(lambda x, y: (u_of(x) / 3.5) ** 2 + ((y - 15) / 13.4) ** 2 <= 1,
             lambda x, y: mix((214, 222, 232), hull_light(x, y) - 0.06 * abs(u_of(x))))
    cv.paint(lambda x, y: (u_of(x) / 1.9) ** 2 + ((y - 10.5) / 3.6) ** 2 <= 1,
             lambda x, y: lerp(can_a, can_b, clamp((y - 7.5) / 6)))
    cv.paint(lambda x, y: ((abs(u_of(x)) - 3.6) / 1.5) ** 2 + ((y - 29.2) / 2.4) ** 2 <= 1,
             lambda x, y: lerp((255, 246, 190), (255, 120, 30), clamp((y - 27.4) / 3.4)))
    return cv.rows()


def wing():
    """An enemy, nose down: a crescent with a body in its hollow and one eye."""
    cv = Canvas(32, 32)
    cv.paint(lambda x, y: math.hypot(x - 16, y - 11) <= 15 and math.hypot(x - 16, y - 3.5) > 12.2 and y > 5,
             lambda x, y: mix(lerp((250, 150, 40), (150, 32, 24), clamp(math.hypot(x - 16, y - 11) / 15) ** 2),
                              1.1 - 0.02 * (x - 8)))
    cv.paint(lambda x, y: abs(math.hypot(x - 16, y - 11) - 13.3) < 0.7 and y > 12 and math.hypot(x - 16, y - 3.5) > 12.2,
             lambda x, y: (255, 226, 130))
    cv.paint(lambda x, y: ((x - 16) / 4.4) ** 2 + ((y - 17.5) / 8.2) ** 2 <= 1,
             lambda x, y: mix((120, 44, 60), 1.25 - 0.05 * (x - 12)))
    cv.paint(lambda x, y: math.hypot(x - 16, y - 21.5) <= 2.5,
             lambda x, y: lerp((230, 255, 210), (60, 220, 90), clamp(math.hypot(x - 16, y - 21.5) / 2.5)))
    return cv.rows()


def pod():
    """An enemy that hovers: a six-sided armoured shell around a red core."""
    cv = Canvas(32, 32)

    def hexd(x, y):
        dx, dy = abs(x - 16), abs(y - 16)
        return max(dx * 0.866 + dy * 0.5, dy)

    cv.paint(lambda x, y: hexd(x, y) <= 14,
             lambda x, y: mix(lerp((110, 150, 200), (40, 60, 104), clamp(hexd(x, y) / 14)),
                              1.2 - 0.022 * (x - 6) - 0.012 * (y - 6)))
    cv.paint(lambda x, y: 9.2 <= hexd(x, y) <= 10.6, lambda x, y: (26, 34, 60))
    cv.paint(lambda x, y: hexd(x, y) <= 14 and (abs(x - 16) < 0.6 or abs(abs(x - 16) * 0.5 - abs(y - 16) * 0.866) < 0.6)
             and hexd(x, y) > 10.6, lambda x, y: (26, 34, 60))
    cv.paint(lambda x, y: math.hypot(x - 16, y - 16) <= 5.4,
             lambda x, y: lerp((255, 240, 200), (220, 30, 40), clamp(math.hypot(x - 16, y - 16) / 5.4) ** 0.7))
    for k in range(6):
        a = math.radians(60 * k + 30)
        cx, cy = 16 + 11.6 * math.cos(a), 16 + 11.6 * math.sin(a)
        cv.paint(lambda x, y, cx=cx, cy=cy: math.hypot(x - cx, y - cy) <= 1.3, lambda x, y: (255, 220, 90))
    return cv.rows()


def gnat(turn):
    """A small enemy: a ring with a bright core and four spikes."""
    cv = Canvas(16, 16)
    for k in range(4):
        a = math.radians(90 * k + turn)
        ca, sa = math.cos(a), math.sin(a)

        def spike(x, y, ca=ca, sa=sa):
            along = (x - 8) * ca + (y - 8) * sa
            across = abs(-(x - 8) * sa + (y - 8) * ca)
            return 3 <= along <= 7.8 and across <= (7.8 - along) * 0.36

        cv.paint(spike, lambda x, y: (255, 170, 240))
    cv.paint(lambda x, y: 2.9 <= math.hypot(x - 8, y - 8) <= 5.6,
             lambda x, y: mix(lerp((236, 80, 214), (110, 24, 130), clamp((x + y - 6) / 20)), 1.0))
    cv.paint(lambda x, y: math.hypot(x - 8, y - 8) <= 2.1,
             lambda x, y: lerp((255, 255, 220), (255, 200, 60), clamp(math.hypot(x - 8, y - 8) / 2.1)))
    return cv.rows(outline=0.6)


def shot():
    """The ship's shot: two bolts side by side."""
    cv = Canvas(16, 16)
    for cx in (4, 12):
        cv.paint(lambda x, y, cx=cx: abs(x - cx) <= 1.6 and 1 <= y <= 15 and
                 (y >= 2.6 or abs(x - cx) <= (y - 1) * 1.0),
                 lambda x, y, cx=cx: lerp((255, 255, 255), (60, 220, 255), clamp(abs(x - cx) / 1.6) ** 1.5))
    return cv.rows(outline=0.75)


def bullet(colour, radius):
    cv = Canvas(8, 8)
    cv.paint(lambda x, y: math.hypot(x - 4, y - 4) <= radius,
             lambda x, y: lerp((255, 255, 255), colour, clamp(math.hypot(x - 4, y - 4) / radius) ** 0.8))
    return cv.rows(outline=0.7)


FIRE = [(0.0, (60, 44, 48)), (0.18, (150, 44, 26)), (0.42, (246, 132, 30)), (0.7, (255, 228, 96)),
        (1.0, (255, 255, 255))]


def explosion(k):
    """Frame k (0-4) of a fireball that swells, then opens into a ring of
    smoke."""
    nz = Noise(500, 64, 4)
    radius = (5.5, 9.5, 12.5, 14.2, 15.4)[k]
    hole = (0, 0, 0, 4.5, 9.0)[k]
    fire = ramp(FIRE, 24)
    rows = []
    for y in range(32):
        row = []
        for x in range(32):
            d = math.hypot(x - 15.5, y - 15.5)
            n = nz(x * 1.7 + k * 9, y * 1.7)
            if d > radius * (0.86 + 0.28 * n) or d < hole * (0.7 + 0.6 * n):
                row.append(CLEAR)
                continue
            heat = 1.12 - d / radius * 0.75 - k * 0.11 + 0.5 * (n - 0.5)
            if k >= 4 and heat < 0.16:
                row.append(CLEAR)                       # the smoke thins out
                continue
            row.append(fire[int(clamp(heat) * 23 + 0.5)] + (255,))
        rows.append(row)
    return rows


def boss():
    """The left half (64x64) of the end-of-level enemy, 128x64 in all: a
    broad hull with a chin that holds the core, gun mounts, engines on its
    back (it flies nose down) and running lights."""
    cv = Canvas(64, 64)
    hull_a, hull_b = (126, 84, 176), (44, 26, 78)

    def light(x, y):
        return 1.16 - 0.006 * x - 0.008 * y

    def u(x):
        return 64 - x                                   # distance from the centre line

    cv.paint(lambda x, y: 20 <= u(x) <= 31 and 1 <= y <= 12,
             lambda x, y: (150, 236, 255) if y < 3.2 else mix((70, 76, 100), light(x, y)))
    cv.paint(lambda x, y: (u(x) / 61.0) ** 2 + ((y - 27) / 21.0) ** 2 <= 1 and y >= 7,
             lambda x, y: mix(lerp(hull_a, hull_b, clamp((y - 6) / 42.0)), light(x, y)))
    cv.paint(lambda x, y: u(x) <= 24 - max(0, y - 40) * 0.95 and 36 <= y <= 62.5,
             lambda x, y: mix(lerp((96, 60, 140), (36, 22, 64), clamp((y - 36) / 26.0)), light(x, y)))
    cv.paint(lambda x, y: (u(x) / 61.0) ** 2 + ((y - 27) / 21.0) ** 2 <= 1 and y >= 7 and
             (abs(u(x) - 17) < 0.55 or abs(u(x) - 39) < 0.55 or abs(u(x) - 53) < 0.55 or abs(y - 27) < 0.55),
             lambda x, y: (30, 18, 52))
    cv.paint(lambda x, y: (u(x) / 61.0) ** 2 + ((y - 27) / 21.0) ** 2 > 0.86 and
             (u(x) / 61.0) ** 2 + ((y - 27) / 21.0) ** 2 <= 1 and y >= 27,
             lambda x, y: (190, 150, 230))
    for (cu, cy, rad) in ((29, 33, 6.2), (47, 26, 4.6)):                # gun mounts
        cv.paint(lambda x, y, cu=cu, cy=cy, rad=rad: math.hypot(u(x) - cu, y - cy) <= rad,
                 lambda x, y, cu=cu, cy=cy, rad=rad: mix(
                     lerp((190, 200, 214), (60, 68, 92), clamp(math.hypot(u(x) - cu, y - cy) / rad)), light(x, y)))
        cv.paint(lambda x, y, cu=cu, cy=cy, rad=rad: math.hypot(u(x) - cu, y - cy - 1) <= rad * 0.38,
                 lambda x, y: (255, 214, 90))
    cv.paint(lambda x, y: math.hypot(u(x), y - 45) <= 11.5, lambda x, y: (26, 16, 44))
    cv.paint(lambda x, y: math.hypot(u(x), y - 45) <= 9.3,
             lambda x, y: lerp((255, 250, 220), (236, 48, 40), clamp(math.hypot(u(x), y - 45) / 9.3) ** 0.8))
    for cu in (8, 22, 34, 45, 55):                                      # running lights
        cy = 27 + 21.0 * math.sqrt(max(0, 1 - (cu / 61.0) ** 2)) - 3.2
        cv.paint(lambda x, y, cu=cu, cy=cy: math.hypot(u(x) - cu, y - cy) <= 1.3, lambda x, y: (120, 255, 236))
    return cv.rows()


PANEL_FILL = (10, 14, 44)               # the text sprites' background (HUD_BG in shooter.s)


def panel():
    """The menu's panel, 192x128, the same when mirrored left to right or top
    to bottom: rounded corners, a bevelled frame, an inner line with a notch
    in the middle of the top and bottom, a stud in each corner.  Returns
    its top left 64x64 and the 64x64 right of that."""
    w, h = 192, 128
    edge, mid, light, line, stud = (4, 6, 22), (64, 84, 150), (150, 182, 238), (56, 214, 226), (240, 250, 255)

    def colour(x, y):
        x, y = min(x, w - 1 - x), min(y, h - 1 - y)     # into the top left quarter
        cx = w // 2 - 1 - x                             # 0 at the middle column
        if x < 7 and y < 7 and math.hypot(6.5 - x, 6.5 - y) > 7:
            return None                                 # outside the round corner
        d = min(x, y)
        if x < 7 and y < 7:
            d = int(7 - math.hypot(6.5 - x, 6.5 - y))
        if d <= 0:
            return edge
        if d == 1:
            return light
        if d in (2, 3):
            return mid
        if d == 4:
            return edge
        if math.hypot(x - 11, y - 11) <= 2.2:
            return stud if math.hypot(x - 10.5, y - 10.5) <= 1.2 else light
        notch = max(0, 6 - abs(cx - 10)) if cx < 17 else 0     # the line dips at the middle
        if y == 8 + (notch if cx >= 10 else 6) and x >= 17:
            return line
        if x == 8 and y >= 17:
            return line
        return PANEL_FILL

    rows = [[(colour(x, y) or (0, 0, 0)) + ((255,) if colour(x, y) else (0,)) for x in range(128)]
            for y in range(64)]
    return rows


def sheet(frames):
    """Frames side by side."""
    h = len(frames[0])
    return [sum((f[y] for f in frames), []) for y in range(h)]


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "."
    os.makedirs(out, exist_ok=True)
    jobs = [(f"shooter_ground{k + 1}", lambda k=k: ground(k)) for k in range(len(THEMES))] + [
        ("shooter_clouds", clouds),
        ("shooter_spr32", lambda: sheet([ship(), ship(bank=True), wing(), pod()] + [explosion(k) for k in range(5)]
                                         + [ship(player=1), ship(bank=True, player=1)])),
        ("shooter_spr16", lambda: sheet([gnat(0), gnat(45), shot()])),
        ("shooter_spr8", lambda: sheet([bullet((255, 120, 20), 2.9), bullet((255, 190, 40), 3.6),
                                        bullet((255, 60, 190), 2.9), bullet((255, 130, 230), 3.6)])),
        ("shooter_boss", boss),
        ("shooter_panel", panel),
    ]
    for name, fn in jobs:
        rows = fn()
        path = os.path.join(out, name + ".png")
        pngio.write(path, len(rows[0]), len(rows), rows)
        print("wrote", path)


if __name__ == "__main__":
    main()
