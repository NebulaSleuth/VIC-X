#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""dume_model - the Dume engine in Python: the blueprint of demos/dume.s.

  dume_model.py BUILDDIR [x y angle_degrees] [-o view.png] [--float]

Reads BUILDDIR/dume_xram.bin and dume_map.json (from dume_conv.py) and draws
one frame the way the 6502 engine does: it walks the BSP front to back,
culls with bounding boxes, transforms and clips segs, and for each screen
column writes the same records the engine writes to C64 RAM (a fill for a
floor or ceiling span, a scaled copy for a piece of wall).  The records are
then scattered into the two descriptor lists in VRAM and the lists run, as
VIC-X's DMA engine would, into a 160x200 picture (written double width,
320x200).  It prints how much work the frame took.

The maths is the engine's: log2/exp tables (dume_conv.LG and EXP) for
multiplications and divisions, exact 8x16 products where the error would
show.  --float does the same in floating point, to see what the tables cost.
"""

import argparse
import json
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pngio  # noqa: E402
from dume_conv import LG, EXP, SINTAB, SEGREC, VATOX, CLIPANGLE, point_angle  # noqa: E402

W, H = 160, 200
NEAR = 4 * 16                       # 4 map units, in 12.4
BUF = (0x00000, 0x07D00)            # the two frame buffers in VRAM
FLIST, PLIST = 0x10000, 0x15000     # the fill list and the piece list in VRAM
MAXF, MAXP = 320, 448               # records a frame
CHECKCOORD = [(3, 0, 2, 1), (3, 0, 2, 0), (3, 1, 2, 0), None, (2, 0, 2, 1), None, (3, 1, 3, 0), None,
              (2, 0, 3, 1), (2, 1, 3, 1), (2, 1, 3, 0)]


class Engine:
    def __init__(self, build, use_float=False, fraction=False):
        self.x = open(os.path.join(build, "dume_xram.bin"), "rb").read()
        self.info = json.load(open(os.path.join(build, "dume_map.json")))
        self.ram = bytearray(65536)
        for xoff, c64, n in self.info["ram_parts"]:
            self.ram[c64:c64 + n] = self.x[xoff:xoff + n]
        self.s = self.info["syms"]
        self.fl = use_float
        self.frac = fraction            # the build takes scaled-copy start fractions (+28)
        self.buf = 0

    # --- RAM access -----------------------------------------------------------
    def b(self, name, i):
        return self.ram[self.s[name] + i]

    def sector(self, i):
        g = lambda lo, hi: struct.unpack("<h", bytes([self.b(lo, i), self.b(hi, i)]))[0]   # noqa: E731
        return dict(floor=g("fl_lo", "fl_hi"), ceil=g("ce_lo", "ce_hi"), light=self.b("sec_light", i),
                    fcol=self.b("sec_fcol", i), ccol=self.b("sec_ccol", i), sky=self.b("sec_flags", i) & 1)

    def tex(self, t):
        g = lambda *ns: sum(self.b(n, t) << (8 * k) for k, n in enumerate(ns))   # noqa: E731
        return dict(addr=g("tx_a0", "tx_a1", "tx_a2"), stride=g("tx_s0", "tx_s1", "tx_s2"),
                    collen=g("tx_l0", "tx_l1"), wmask=self.b("tx_wmask", t), h2=g("tx_h0", "tx_h1"))

    # --- maths: a * b >> shift and a << shift / b, non-negative ------------------
    def mul(self, a, b, shift=0):
        if a == 0 or b == 0:
            return 0
        if self.fl:
            return int(a * b / 2 ** shift)
        return EXP(LG(a) + LG(b) - 1024 * shift)

    def div(self, a, b, shift=0):
        if a == 0:
            return 0
        if self.fl:
            return int(a * 2 ** shift / b)
        return EXP(LG(a) + 1024 * shift - LG(b))

    def smul(self, a, b, shift=0):
        return (-1 if (a < 0) != (b < 0) else 1) * self.mul(abs(a), abs(b), shift)

    def sdiv(self, a, b, shift=0):
        return (-1 if (a < 0) != (b < 0) else 1) * self.div(abs(a), abs(b), shift)

    # --- a frame ----------------------------------------------------------------
    def render(self, px, py, ang):
        self.px, self.py, self.ang = px, py, ang & 0xFFFF
        a = (ang >> 6) & 1023
        self.cos = SINTAB[(a + 256) & 1023]
        self.sin = SINTAB[a]
        sec = self.x[self.locate(px, py)]
        vs = self.sector(sec)
        self.viewz = vs["floor"] + self.info["viewz"]
        self.bg = (vs["ccol"], vs["fcol"])
        self.solid = [0] * W
        self.nsolid = 0
        self.ceilclip = [-1] * W
        self.floorclip = [H] * W
        self.frec = []                  # fill records: [dst0 dst1 dst2 0 w 0 h], value
        self.prec = []                  # piece records: [src0 src1 src2 0 dst0 dst1 dst2 0 1 0 h], step, fraction
        base = BUF[self.buf]
        self.frec.append([bytearray([base & 255, base >> 8, base >> 16, 0, 160, 0, 100]), self.bg[0]])
        b2 = base + 100 * W
        self.frec.append([bytearray([b2 & 255, (b2 >> 8) & 255, b2 >> 16, 0, 160, 0, 100]), self.bg[1]])
        self.stats = dict(nodes=0, ssecs=0, segs=0, segs_drawn=0, runs=0, cols=0, bbox=0, bbox_fail=0,
                          skipped=0, merged=0)
        self.walk(self.info["root"])
        return self.frec, self.prec

    def locate(self, x, y):
        node = self.info["root"]
        while True:
            ch, n = self.child(node, self.side(node, x, y))
            if n:
                return ch << 3
            node = ch

    def child(self, a, side):
        r, l, nr, nl = struct.unpack_from("<HHBB", self.ram, a + 8)
        return (r, nr) if side == 0 else (l, nl)

    def side(self, a, x, y):
        nx, ny, ndx, ndy = struct.unpack_from("<hhhh", self.ram, a)
        if ndx == 0:
            return int(ndy > 0) if x <= nx else int(ndy < 0)
        if ndy == 0:
            return int(ndx < 0) if y <= ny else int(ndx > 0)
        # sign of ndy * (x - nx) - (y - ny) * ndx: exact 16x16 products
        left = ndy * (x - nx)
        right = (y - ny) * ndx
        return 0 if right < left else 1

    def walk(self, a):
        self.stats["nodes"] += 1
        side = self.side(a, self.px, self.py)
        for k in (side, side ^ 1):
            if k != side and not self.bbox_visible(a, k):
                return
            ch, n = self.child(a, k)
            if n:
                self.subsector(ch << 3, n)
            else:
                self.walk(ch)
            if self.nsolid == W:
                return

    def bbox_visible(self, a, k):
        """the id Tech 1 bounding box test: the box's two silhouette corners
        as angles, then columns, then is any of them still open?"""
        self.stats["bbox"] += 1
        box = self.ram[a + 14 + 4 * k:a + 18 + 4 * k]
        sh = self.info["bbshift"]
        ox, oy = self.info["origin"]
        bb = [(box[0] << sh) + oy, (box[1] << sh) + oy, (box[2] << sh) + ox, (box[3] << sh) + ox]
        bx = 0 if self.px <= bb[2] else 1 if self.px < bb[3] else 2
        by = 0 if self.py >= bb[0] else 1 if self.py > bb[1] else 2
        pos = by * 4 + bx
        if pos == 5:
            return True
        cc = CHECKCOORD[pos]
        a1 = (point_angle(bb[cc[0]] - self.px, bb[cc[1]] - self.py) - self.ang) & 0xFFFF
        a2 = (point_angle(bb[cc[2]] - self.px, bb[cc[3]] - self.py) - self.ang) & 0xFFFF
        span = (a1 - a2) & 0xFFFF
        if span >= 0x8000:
            return True
        t = (a1 + CLIPANGLE) & 0xFFFF
        if t > 2 * CLIPANGLE:
            t -= 2 * CLIPANGLE
            if t >= span:
                return self.cull()
            a1 = CLIPANGLE
        t = (CLIPANGLE - a2) & 0xFFFF
        if t > 2 * CLIPANGLE:
            t -= 2 * CLIPANGLE
            if t >= span:
                return self.cull()
            a2 = -CLIPANGLE & 0xFFFF
        x1 = VATOX[((a1 + CLIPANGLE) & 0xFFFF) >> 5]
        x2 = VATOX[((a2 + CLIPANGLE) & 0xFFFF) >> 5]
        x1, x2 = max(0, x1 - 1), min(W - 1, x2)            # a column's grace each side
        for c in range(x1, x2 + 1):
            if not self.solid[c]:
                return True
        return self.cull()

    def cull(self):
        self.stats["bbox_fail"] += 1
        return False

    def view(self, wx, wy):
        """view-space X (right) and Z (forward), 12.4 fixed point"""
        dx, dy = wx - self.px, wy - self.py
        Z = self.smul(dx, self.cos, 10) + self.smul(dy, self.sin, 10)
        X = self.smul(dx, self.sin, 10) - self.smul(dy, self.cos, 10)
        return X, Z

    def project(self, X, Z):
        """screen x in 8.8 (column c is c * 256 to c * 256 + 255)"""
        v = 20480 + self.sdiv(X * 20480, Z) if self.fl else \
            20480 + (1 if X >= 0 else -1) * (EXP(LG(abs(X)) + LG(20480) - LG(Z)) if X else 0)
        return max(-(1 << 21), min((1 << 21) - 1, v))

    def subsector(self, addr, n):
        self.stats["ssecs"] += 1
        for k in range(n):
            rec = self.x[addr + 2 + SEGREC * k:addr + 2 + SEGREC * (k + 1)]
            self.seg(struct.unpack("<hhhhhHBBBBBBBBBBH", rec))

    def seg(self, r):
        v1x, v1y, v2x, v2y, uoff, length, fsec, bsec, tmid, tup, tlo, flags, tt0, tt1, tt2, _, line = r
        self.stats["segs"] += 1
        # the back of the seg, or edge on?  sign of (v2-v1) x (p-v1), exactly
        if (v2x - v1x) * (self.py - v1y) >= (v2y - v1y) * (self.px - v1x):
            return
        X1, Z1 = self.view(v1x, v1y)
        X2, Z2 = self.view(v2x, v2y)
        if Z1 < NEAR and Z2 < NEAR:
            return
        fs = self.sector(fsec)
        bs = self.sector(bsec) if bsec != 0xFF else None
        if bs is not None and bs["ceil"] == fs["ceil"] and bs["floor"] == fs["floor"] \
                and bs["ccol"] == fs["ccol"] and bs["fcol"] == fs["fcol"]:
            return                                     # nothing to draw, nothing hidden
        tid = tmid or tup or tlo
        wfull = (self.tex(tid)["wmask"] + 1) * 2 if tid else 1
        u1 = uoff % wfull                               # (a power of two: an AND)
        u2 = u1 + length
        if Z1 < NEAR:                                   # near clip
            f = self.div(NEAR - Z1, Z2 - Z1, 16)
            X1 += self.smul(X2 - X1, f, 16)
            u1 += self.mul(length, f, 16)
            Z1 = NEAR
        elif Z2 < NEAR:
            f = self.div(NEAR - Z2, Z1 - Z2, 16)
            X2 += self.smul(X1 - X2, f, 16)
            u2 -= self.mul(length, f, 16)
            Z2 = NEAR
        sx1, sx2 = self.project(X1, Z1), self.project(X2, Z2)
        if sx1 >= sx2:
            return
        c1 = max(0, (sx1 - 128 + 255) >> 8)             # columns whose centre is in [sx1, sx2)
        c2 = min(W - 1, ((sx2 - 128 + 255) >> 8) - 1)
        if c1 > c2:
            return
        S1 = min(65535, self.div(160 * 16 * 4096, Z1))  # rows per map unit, 4.12
        S2 = min(65535, self.div(160 * 16 * 4096, Z2))
        US1 = self.mul(u1, S1, 4)                       # u * S / 16, 24 bits
        US2 = self.mul(u2, S2, 4)
        span = sx2 - sx1
        dS = self.sdiv(S2 - S1, span, 24)               # per column, 16.16
        dUS = self.sdiv(US2 - US1, span, 16)            # per column, 24.8
        x0 = c1 * 256 + 128 - sx1                       # first column's centre past sx1, 8.8
        S = (S1 << 16) + self.smul(dS, x0, 8)
        US = (US1 << 8) + self.smul(dUS, x0, 8)
        closed = bs is None or bs["ceil"] <= fs["floor"] or bs["floor"] >= fs["ceil"]
        self.stats["segs_drawn"] += 1
        light = fs["light"] + (-1 if flags & 0x40 else 1 if flags & 0x80 else 0)
        sg = dict(fs=fs, bs=bs, tmid=tmid, tup=tup, tlo=tlo, light=max(0, min(15, light)))
        self.prep(sg, tt0, tt1, tt2)
        self.last = [None, None]                        # the seg's last ceiling and floor fill
        # the rows of the seg's heights step across the columns like S does
        # (row = 100 - h S): 16.16 accumulators, set at the first column
        self.R, self.dR = {}, {}
        for k in ("top", "bottom", "high", "low"):
            if k in sg:
                self.R[k] = (100 << 16) - self.smul(sg[k], S, 12)
                self.dR[k] = -self.smul(sg[k], dS, 12)
        c = c1
        while c <= c2:
            if not self.solid[c]:
                self.stats["runs"] += 1
                self.column(sg, c, max(1, min(65535, S >> 16)), max(0, US >> 8))
            c += 1
            S += dS
            US += dUS
            for k in self.R:
                self.R[k] += self.dR[k]
        if closed:
            for c in range(c1, c2 + 1):
                self.mark_solid(c)

    def mark_solid(self, c):
        if not self.solid[c]:
            self.solid[c] = 1
            self.nsolid += 1

    def prep(self, sg, tt0, tt1, tt2):
        fs, bs = sg["fs"], sg["bs"]
        vz = self.viewz
        sg["top"] = fs["ceil"] - vz
        sg["bottom"] = fs["floor"] - vz
        if bs is None:
            sg["markc"] = sg["markf"] = True
            sg["mid_tm"] = tt0 + sg["top"]             # texel at the eye's row, map units
        else:
            sg["high"] = bs["ceil"] - vz
            sg["low"] = bs["floor"] - vz
            if fs["sky"] and bs["sky"]:
                sg["high"] = sg["top"]
            sg["markc"] = sg["high"] != sg["top"] or bs["ccol"] != fs["ccol"]
            sg["markf"] = sg["low"] != sg["bottom"] or bs["fcol"] != fs["fcol"]
            if bs["ceil"] <= fs["floor"] or bs["floor"] >= fs["ceil"]:
                sg["markc"] = sg["markf"] = True        # closed: like a solid wall
            if sg["tup"] and sg["high"] < sg["top"]:
                sg["up_tm"] = tt1 + sg["top"]
            if sg["tlo"] and sg["low"] > sg["bottom"]:
                sg["lo_tm"] = tt2 + sg["low"]
        # a plane seen from behind is not drawn (it still clips)
        sg["drawc"] = sg["markc"] and (sg["top"] > 0 or fs["sky"])
        sg["drawf"] = sg["markf"] and sg["bottom"] < 0

    def rows(self, k, S):
        """screen row of the seg's height k (top, bottom, high, low) at this column, 8.8"""
        return max(-(1 << 22), min(1 << 22, self.R[k] >> 8))

    def column(self, sg, c, S, US):
        self.stats["cols"] += 1
        cc, fc = self.ceilclip[c], self.floorclip[c]
        yl = max((self.rows("top", S) + 255) >> 8, cc + 1)
        yh = min(self.rows("bottom", S) >> 8, fc - 1)
        fs = sg["fs"]
        if sg["drawc"] and yl - 1 > cc:
            self.fill(0, c, cc + 1, min(yl - 1, fc - 1), fs["ccol"])
        if sg["drawf"] and yh + 1 < fc:
            self.fill(1, c, max(yh + 1, cc + 1), fc - 1, fs["fcol"])
        u = self.div(US, S, 4) if US else 0             # US = u * S / 16
        istep = min(65535, self.div(1 << 19, S))       # half-texels per row, 8.8
        shade = self.ram[self.s["lighttab"] + sg["light"] * 64 + min(63, S >> 8)]
        if sg["bs"] is None:
            if sg["tmid"]:
                self.piece(c, yl, yh, sg["tmid"], sg["mid_tm"], istep, u, shade)
            self.ceilclip[c], self.floorclip[c] = H, -1
            self.mark_solid(c)
            return
        if "up_tm" in sg:
            mid = min(self.rows("high", S) >> 8, fc - 1)
            if mid >= yl:
                self.piece(c, yl, mid, sg["tup"], sg["up_tm"], istep, u, shade)
                self.ceilclip[c] = mid
            else:
                self.ceilclip[c] = yl - 1
        elif sg["markc"]:
            self.ceilclip[c] = yl - 1
        if "lo_tm" in sg:
            mid = max((self.rows("low", S) + 255) >> 8, self.ceilclip[c] + 1)
            if mid <= yh:
                self.piece(c, mid, yh, sg["tlo"], sg["lo_tm"], istep, u, shade)
                self.floorclip[c] = mid
            else:
                self.floorclip[c] = yh + 1
        elif sg["markf"]:
            self.floorclip[c] = yh + 1
        if self.ceilclip[c] >= self.floorclip[c] - 1:
            self.mark_solid(c)

    def fill(self, kind, c, y1, y2, col):
        if y2 < y1:
            return
        n = y2 - y1 + 1
        # the background already has it (the viewer's sector's colours,
        # ceiling above the middle row, floor from it down)
        if (kind == 0 and col == self.bg[0] and y2 < 100) or (kind == 1 and col == self.bg[1] and y1 >= 100):
            self.stats["skipped"] += 1
            return
        last = self.last[kind]
        if last and last[1] == c - 1 and last[2] == y1 and last[3] == n and last[4] == col:
            self.frec[last[0]][0][4] += 1               # one column wider
            self.last[kind] = (last[0], c, y1, n, col)
            self.stats["merged"] += 1
            return
        if len(self.frec) >= MAXF:
            return
        d = BUF[self.buf] + y1 * W + c
        self.frec.append([bytearray([d & 255, (d >> 8) & 255, d >> 16, 0, 1, 0, n]), col])
        self.last[kind] = (len(self.frec) - 1, c, y1, n, col)

    def piece(self, c, y1, y2, tid, tm, istep, u, shade):
        if y2 < y1 or len(self.prec) >= MAXP:
            return
        t = self.tex(tid)
        # half-texel (8.8) at row y1: tm * 128 + (y1 - 100) * istep, exactly
        t8 = tm * 128 + (y1 - 100) * istep
        t0 = t8 >> 8
        frac = t8 & 255 if self.frac else 0
        if t0 < 0 or t0 > t["collen"] - 1:
            frac = 0
        t0 = max(0, min(t["collen"] - 1, t0))
        col = (u >> 1) & t["wmask"]
        src = t["addr"] + shade * t["stride"] + col * t["collen"] + t0
        d = BUF[self.buf] + y1 * W + c
        self.prec.append([bytearray([src & 255, (src >> 8) & 255, src >> 16, 0,
                                     d & 255, (d >> 8) & 255, d >> 16, 0, 1, 0, y2 - y1 + 1]), istep, frac])

    # --- VIC-X: the scatter and the two lists --------------------------------------
    def draw(self, frec, prec):
        vram = bytearray(0x20000)
        trans = self.info["trans"]
        for i, (r, v) in enumerate(frec):               # scatter: +6-+12 and +18 of each slot
            o = FLIST + 32 * i
            vram[o + 6:o + 13] = r
            vram[o + 18] = v
        for i, (r, st, fr) in enumerate(prec):          # +2-+12 and +26-+28
            o = PLIST + 32 * i
            vram[o + 2:o + 13] = r
            vram[o + 26:o + 29] = bytes([st & 255, st >> 8, fr])
        for i in range(len(frec)):
            o = FLIST + 32 * i
            dst = vram[o + 6] | vram[o + 7] << 8 | vram[o + 8] << 16
            w, h, v = vram[o + 10], vram[o + 12], vram[o + 18]
            for y in range(h):
                for x in range(w):
                    vram[dst + y * W + x] = v
        for i in range(len(prec)):
            o = PLIST + 32 * i
            src = vram[o + 2] | vram[o + 3] << 8 | vram[o + 4] << 16
            dst = vram[o + 6] | vram[o + 7] << 8 | vram[o + 8] << 16
            h, step, fr = vram[o + 12], vram[o + 26] | vram[o + 27] << 8, vram[o + 28]
            for y in range(h):
                v = self.x[src + ((fr + y * step) >> 8)]
                if v != trans:
                    vram[dst + y * W] = v
        b = BUF[self.buf]
        return vram[b:b + W * H]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("build")
    ap.add_argument("view", nargs="*", type=float)
    ap.add_argument("-o", default=None)
    ap.add_argument("--float", action="store_true")
    ap.add_argument("--fraction", action="store_true", help="a build with scaled-copy start fractions")
    args = ap.parse_args()
    e = Engine(args.build, args.float, args.fraction)
    if args.view:
        x, y, a = args.view
        ang = int(a * 65536 / 360) & 0xFFFF
    else:
        x, y, ang = e.info["start"]
    frec, prec = e.render(int(x), int(y), ang)
    fb = e.draw(frec, prec)
    pal = [tuple(e.x[4 * i:4 * i + 3]) for i in range(256)]
    rows = [[pal[fb[y * W + x // 2]] + (255,) for x in range(2 * W)] for y in range(H)]
    out = args.o or os.path.join(args.build, "dume-model.png")
    pngio.write(out, 2 * W, H, rows)
    print(f"viewz {e.viewz}; {e.stats}; fills {len(frec)}, pieces {len(prec)}; {out}")


if __name__ == "__main__":
    main()
