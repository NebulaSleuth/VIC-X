#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""dume_conv - turn one map of a WAD (Freedoom) into the Dume demo's data.

  dume_conv.py FREEDOOM1.WAD E1M1 OUTDIR [--budget BYTES]

Writes OUTDIR/dume_xram.bin (everything the demo keeps in XRAM, loaded at
XRAM 0), OUTDIR/dume/dume_map.inc (its addresses and constants, for ca65)
and OUTDIR/dume_map.json (the same, for tools/dume_model.py).

XRAM layout (all addresses from 0):
  palette      1024 bytes, the WAD's PLAYPAL as VIC-X entries (R G B 0)
  RAM image    copied to C64 RAM at RAM_C64 at start: maths tables, then
               the map's sectors, textures and BSP nodes (see below)
  subsectors   one record per subsector, 8-byte aligned: sector, 0, then
               24 bytes per seg: v1 x, y, v2 x, y (s16), texture x at v1
               (s16), length, front and back sector ($FF none), middle,
               upper and lower texture (0 none), flags (bit 0 lower
               unpegged, 1 upper unpegged, 2 two-sided, 6 darker, 7
               lighter), the texel at the top of the middle, upper and
               lower wall (0-255, full res), 0, linedef (u16)
  grid         collision grid, page aligned: 256 cells a row, 16 map
               units a cell (GRID_SHIFT), the sector at the cell's centre
               or $FF where a wall is closer than RADIUS
  textures     each wall texture at half width and half height, column by
               column (COLLEN texels a column: the texture's height, made
               longer where a wall needs it to wrap), in SHADES pre-shaded
               copies made with the WAD's COLORMAP

The RAM image (C64 RAM, from RAM_C64):
  tables       page-aligned, see TABLES below
  sectors      structure of arrays, NSECT each: floor lo/hi, ceil lo/hi,
               light (0-15), floor colour, ceiling colour, flags (bit 0 sky)
  textures     structure of arrays, NTEX + 1 each (0 = none): XRAM address
               of shade 0 (3 bytes), shade stride (3), column length (2),
               width mask (1), height in texels (2), height in map units (2)
  nodes        22 bytes each, see node_record()

The demo draws a Doom-format map with its own engine; nothing here comes
from any id Software release.  Freedoom's data is under its own BSD-style
licence (COPYING.txt in the Freedoom release).
"""

import argparse
import json
import math
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import wad as wadlib  # noqa: E402

RAM_C64 = 0x6000                 # where the RAM image goes in C64 RAM
RAM_END = 0xC000                 # first byte after the image's room ($6000-$BFFF)
RAM_HI = 0xE000                  # a second room under the KERNAL: $E000-$FFEF
RAM_HI_END = 0xFFF0
SEGREC = 24
NODEREC = 22
VIEWZ = 41                       # eye height over the floor

# --- maths shared by the engine and its model --------------------------------
LOGBITS = 10                     # log2 values in 1/1024ths


def LG(v):
    """log2(v) * 1024 for 1 <= v < 2^32, the 6502's way: the 10 bits after
    the leading 1 index a 1024-entry table."""
    assert v >= 1
    n = v.bit_length() - 1
    if n >= 10:
        idx = (v >> (n - 10)) & 1023
    else:
        idx = (v << (10 - n)) & 1023
    return n * 1024 + LOGTAB[idx]


def EXP(L):
    """2^(L / 1024), as an integer (L may be negative: then 0 or small)."""
    n = L >> 10
    m = EXPTAB[L & 1023]            # 2^(f/1024) * 32768
    if n >= 15:
        return m << (n - 15)
    if n < -1:
        return 0
    return m >> (15 - n)


LOGTAB = [round(1024 * math.log2(1 + i / 1024)) for i in range(1024)]
LOGTAB = [min(v, 1023) for v in LOGTAB]
EXPTAB = [min(65535, round(32768 * 2 ** (f / 1024))) for f in range(1024)]
SINTAB = [round(16384 * math.sin(2 * math.pi * a / 1024)) for a in range(1024)]
# atan(2^-(d/1024)) in binary angle units (65536 a turn), d = 8 * i + 4
ATANTAB = [round(math.atan(2 ** (-(8 * i + 4) / 1024)) * 32768 / math.pi) for i in range(1024)]
CLIPANGLE = 0x2000               # half the field of view (45 degrees)
# the column of a view-relative angle (positive = left), angle + $2000 >> 5
VATOX = [max(0, min(160, math.floor(80 - 80 * math.tan((i * 32 - CLIPANGLE) * math.pi / 32768))))
         for i in range(513)]


def point_angle(dx, dy):
    """atan2(dy, dx) in binary angle units, the engine's way (log tables)"""
    if dx == 0 and dy == 0:
        return 0

    def at(small, big):
        if small == 0:
            return 0
        d = LG(big) - LG(small)
        if d < 8192:
            return ATANTAB[d >> 3]
        return EXP(LG(10430) - d)
    if dx >= 0:
        if dy >= 0:
            a = at(dy, dx) if dx > dy else 0x4000 - at(dx, dy)
        else:
            dy = -dy
            a = -at(dy, dx) if dx > dy else -0x4000 + at(dx, dy)
    else:
        dx = -dx
        if dy >= 0:
            a = 0x8000 - at(dy, dx) if dx > dy else 0x4000 + at(dx, dy)
        else:
            dy = -dy
            a = 0x8000 + at(dy, dx) if dx > dy else 0xC000 - at(dx, dy)
    return a & 0xFFFF


def tables():
    """The engine's tables, as (name, bytes): page-aligned in the RAM image."""
    out = []
    lo = lambda vals: bytes(v & 255 for v in vals)          # noqa: E731
    hi = lambda vals: bytes((v >> 8) & 255 for v in vals)   # noqa: E731
    # quarter squares for 8x8 multiplies: sq(n) = n*n // 4, n 0-511
    sq = [n * n // 4 for n in range(512)]
    out += [("sqr_lo", lo(sq)), ("sqr_hi", hi(sq))]
    # and for the difference, indexed by (a - b) & 511 offset by 255: sq(|n - 255|)
    sqm = [((n - 255) ** 2) // 4 for n in range(512)]
    out += [("sqm_lo", lo(sqm)), ("sqm_hi", hi(sqm))]
    out += [("log_lo", lo(LOGTAB)), ("log_hi", hi(LOGTAB))]
    out += [("exp_lo", lo(EXPTAB)), ("exp_hi", hi(EXPTAB))]
    out += [("sin_lo", lo(SINTAB)), ("sin_hi", hi(SINTAB))]
    # bit length of a byte (0 for 0)
    out += [("bitlen", bytes(v.bit_length() for v in range(256)))]
    out += [("atan_lo", lo(ATANTAB)), ("atan_hi", hi(ATANTAB))]
    out += [("vatox", bytes(VATOX))]
    return out


# --- light -------------------------------------------------------------------

def shade_levels(n):
    """The COLORMAP levels of the n pre-shaded copies (0 = full light)."""
    return [round(k * 28 / (n - 1)) for k in range(n)]


def light_table(nshades):
    """lighttab[lightnum * 64 + j]: the shade copy for a sector light class
    (0-15) at scale index j = S * 16 (0-47, S in rows per map unit), as in
    the id Tech 1 renderer's scalelight[][]."""
    levels = shade_levels(nshades)
    out = []
    for i in range(16):
        startmap = ((15 - i) * 2) * 32 // 16
        row = []
        for j in range(64):
            jj = min(j, 47)
            lev = max(0, min(31, startmap - jj // 2))
            row.append(min(range(nshades), key=lambda k: abs(levels[k] - lev)))
        out += row
    return bytes(out)


# --- conversion --------------------------------------------------------------

def nearest(pal, rgb, avoid=()):
    best, bd = 0, 1 << 30
    for i, c in enumerate(pal):
        if i in avoid:
            continue
        d = sum((c[k] - rgb[k]) ** 2 for k in range(3))
        if d < bd:
            best, bd = i, d
    return best


def node_record(nd, children, nsegs, origin, shift):
    """22 bytes: partition x, y, dx, dy (s16); right and left child (u16:
    a node's C64 address, or a subsector's XRAM address / 8); right and
    left seg counts (0 = the child is a node); right and left bounding box
    (top, bottom, left, right; map units - origin, >> shift, rounded out)."""
    ox, oy = origin

    def box(b):
        top, bottom, left, right = b
        return bytes([max(0, min(255, (top - oy + (1 << shift) - 1) >> shift)),
                      max(0, min(255, (bottom - oy) >> shift)),
                      max(0, min(255, (left - ox) >> shift)),
                      max(0, min(255, (right - ox + (1 << shift) - 1) >> shift))])
    return (struct.pack("<hhhhHHBB", nd.x, nd.y, nd.dx, nd.dy, children[0], children[1], nsegs[0], nsegs[1])
            + box(nd.rbox) + box(nd.lbox))


RADIUS = 16                      # how close the viewer may come to a wall


def locate(m, x, y):
    """the sector at (x, y), by the BSP"""
    n = len(m.nodes) - 1
    while True:
        nd = m.nodes[n]
        if nd.dx == 0:
            side = int(nd.dy > 0) if x <= nd.x else int(nd.dy < 0)
        elif nd.dy == 0:
            side = int(nd.dx < 0) if y <= nd.y else int(nd.dx > 0)
        else:
            side = 0 if (y - nd.y) * nd.dx < nd.dy * (x - nd.x) else 1
        c = nd.right if side == 0 else nd.left
        if c & wadlib.NF_SUBSECTOR:
            sg = m.segs[m.subsectors[c & 0x7FFF].first]
            ld = m.lines[sg.line]
            return m.sides[ld.right if sg.side == 0 else ld.left].sector
        n = c


def grid(m, ox, oy, sh, gw, gh):
    cell = 1 << sh
    g = bytearray(gw * gh)
    for gy in range(gh):
        for gx in range(gw):
            g[gy * gw + gx] = locate(m, ox + gx * cell + cell // 2, oy + gy * cell + cell // 2) & 0xFF
    for ld in m.lines:
        blocking = ld.left == 0xFFFF or not (ld.flags & wadlib.ML_TWOSIDED) or (ld.flags & 1)
        if not blocking:
            continue
        a, b = m.vertices[ld.v1], m.vertices[ld.v2]
        x0, x1 = sorted((a.x, b.x))
        y0, y1 = sorted((a.y, b.y))
        dx, dy = b.x - a.x, b.y - a.y
        ll = dx * dx + dy * dy or 1
        for gy in range(max(0, (y0 - RADIUS - oy) >> sh), min(gh, ((y1 + RADIUS - oy) >> sh) + 1)):
            for gx in range(max(0, (x0 - RADIUS - ox) >> sh), min(gw, ((x1 + RADIUS - ox) >> sh) + 1)):
                cx, cy = ox + gx * cell + cell // 2, oy + gy * cell + cell // 2
                t = max(0, min(1, ((cx - a.x) * dx + (cy - a.y) * dy) / ll))
                if math.hypot(cx - a.x - t * dx, cy - a.y - t * dy) < RADIUS:
                    g[gy * gw + gx] = 0xFF
    return bytes(g)


def convert(wadpath, mapname, budget):
    w = wadlib.Wad(wadpath)
    m = w.map(mapname)
    pal = w.palette()
    cmaps = w.colormaps()
    flats = {}

    # sectors: colours from the average of each flat, lit like the sector
    def flat_colour(name, light, ceiling):
        if name == "F_SKY1":
            return None
        if name not in flats:
            d = w.flat(name)
            rgb = [sum(pal[b][k] for b in d) / len(d) for k in range(3)]
            flats[name] = nearest(pal, rgb)
        lev = max(0, min(31, ((15 - (light >> 4)) * 2 * 32 // 16) - 10 + (2 if ceiling else 0)))   # a middle distance
        return cmaps[lev][flats[name]]

    # textures used, and how far each wall needs a texture's column to run
    names = sorted({t for s in m.sides for t in (s.upper, s.lower, s.middle) if t != "-"})
    tid = {n: i + 1 for i, n in enumerate(names)}
    tsize = {n: w.texture_size(n) for n in names}
    need = {n: tsize[n][1] for n in names}         # texels a column must hold (full res)
    sky = [s.ceilpic == "F_SKY1" for s in m.sectors]

    def use(tex, tmid_ref, top, height, rowoff):
        """a wall from world height `top' down `height' units, texel 0 at
        world height tmid_ref (+ rowoff); returns the texel at its top"""
        if tex == "-" or height <= 0:
            return 0
        H = tsize[tex][1]
        t0 = (tmid_ref - top + rowoff) % H
        need[tex] = max(need[tex], t0 + height + 2)
        return t0

    segs_out = []
    for sg in m.segs:
        ld = m.lines[sg.line]
        side = m.sides[ld.right if sg.side == 0 else ld.left]
        other = None
        if ld.flags & wadlib.ML_TWOSIDED and ld.left != 0xFFFF:
            other = m.sides[ld.left if sg.side == 0 else ld.right]
        fs = m.sectors[side.sector]
        bs = m.sectors[other.sector] if other else None
        mid, up, lo = side.middle, side.upper, side.lower
        tt = [0, 0, 0]                              # texel at the top: mid, upper, lower
        if bs is None:
            ref = fs.floor + tsize[mid][1] if (ld.flags & wadlib.ML_DONTPEGBOTTOM and mid != "-") else fs.ceil
            tt[0] = use(mid, ref, fs.ceil, fs.ceil - fs.floor, side.yoff)
            up = lo = "-"
        else:
            mid = "-"                               # masked middles are not drawn
            if sky[side.sector] and sky[other.sector]:
                up = "-"
            if bs.ceil < fs.ceil and up != "-":
                ref = fs.ceil if ld.flags & wadlib.ML_DONTPEGTOP else bs.ceil + tsize[up][1]
                tt[1] = use(up, ref, fs.ceil, fs.ceil - bs.ceil, side.yoff)
            else:
                up = "-" if bs.ceil >= fs.ceil else up
            if bs.floor > fs.floor and lo != "-":
                ref = fs.ceil if ld.flags & wadlib.ML_DONTPEGBOTTOM else bs.floor
                tt[2] = use(lo, ref, bs.floor, bs.floor - fs.floor, side.yoff)
            else:
                lo = "-" if bs.floor <= fs.floor else lo
        v1, v2 = m.vertices[sg.v1], m.vertices[sg.v2]
        length = round(math.hypot(v2.x - v1.x, v2.y - v1.y))
        contrast = 0x40 if v1.y == v2.y else 0x80 if v1.x == v2.x else 0   # -1 / +1 light
        flags = ((1 if ld.flags & wadlib.ML_DONTPEGBOTTOM else 0) | (2 if ld.flags & wadlib.ML_DONTPEGTOP else 0)
                 | (4 if bs is not None else 0) | contrast)
        assert all(0 <= t < 256 for t in tt)
        rec = struct.pack("<hhhhhHBBBBBBBBBBH", v1.x, v1.y, v2.x, v2.y,
                          (sg.offset + side.xoff), length,
                          side.sector, other.sector if bs is not None else 0xFF,
                          tid.get(mid, 0), tid.get(up, 0), tid.get(lo, 0), flags,
                          tt[0], tt[1], tt[2], 0, sg.line)
        assert len(rec) == SEGREC
        segs_out.append(rec)

    # --- texture data: half width, half height, column by column ---------
    def shaded(levels):
        out = {}
        for n in names:
            W, H = tsize[n]
            _, _, rows = w.texture(n)
            w2, h2 = max(1, W // 2), max(1, H // 2)
            collen = (need[n] + 1) // 2 + 1
            cols = []
            for x in range(w2):
                col = [rows[(2 * y) % H][2 * x] for y in range(h2)]
                col = [c if c is not None else 0 for c in col]
                cols.append([col[y % h2] for y in range(collen)])
            out[n] = (w2, h2, collen, cols)
        return out

    base = shaded(None)
    one = sum(w2 * collen for (w2, h2, collen, cols) in base.values())

    # palette entries no texture uses, for the scaled copy's transparent value
    used = set()
    for (_, _, _, cols) in base.values():
        for c in cols:
            used.update(c)

    # how many shades fit the budget
    fixed = 1024 + 32768 + len(segs_out) * SEGREC + len(m.subsectors) * 8
    nshades = max(2, min(8, (budget - fixed) // one))
    levels = shade_levels(nshades)
    allused = set()
    for lev in levels:
        allused.update(cmaps[lev][c] for c in used)
    free = [i for i in range(1, 256) if i not in allused]
    if free:
        trans = free[-1]
        remap = None
    else:
        # the rarest colour gives way to its nearest neighbour
        counts = {}
        for (_, _, _, cols) in base.values():
            for c in cols:
                for v in c:
                    for lev in levels:
                        counts[cmaps[lev][v]] = counts.get(cmaps[lev][v], 0) + 1
        trans = min(counts, key=lambda k: counts[k] if k else 1 << 30)
        remap = nearest(pal, pal[trans], avoid=(trans,))

    # --- C64 RAM: tables and map data, placed first-fit in two rooms -------
    tabs = tables()
    tabs.append(("lighttab", light_table(nshades)))
    nsect = len(m.sectors)
    ntex = len(names)
    sect_names = ("fl_lo", "fl_hi", "ce_lo", "ce_hi", "sec_light", "sec_fcol", "sec_ccol", "sec_flags")
    tex_names = ("tx_a0", "tx_a1", "tx_a2", "tx_s0", "tx_s1", "tx_s2", "tx_l0", "tx_l1",
                 "tx_wmask", "tx_h0", "tx_h1", "tx_H0", "tx_H1")
    blobs = [(n, len(b), 256) for n, b in tabs]
    blobs.append(("nodes", len(m.nodes) * NODEREC, 1))
    blobs += [(n, nsect, 1) for n in sect_names]
    blobs += [(n, ntex + 1, 1) for n in tex_names]
    rooms = [[RAM_C64, RAM_END, bytearray()], [RAM_HI, RAM_HI_END, bytearray()]]
    syms = {}
    for name, size, align in sorted(blobs, key=lambda b: -b[1]):
        for room in rooms:
            at = room[0] + len(room[2])
            pad = (-at) % align
            if at + pad + size <= room[1]:
                room[2] += bytes(pad + size)
                syms[name] = at + pad
                break
        else:
            raise SystemExit(f"{mapname}: no room in C64 RAM for {name} ({size} bytes)")

    def put(name, data):
        for room in rooms:
            if room[0] <= syms[name] < room[1]:
                o = syms[name] - room[0]
                assert len(data) <= len(room[2]) - o
                room[2][o:o + len(data)] = data
                return
        raise AssertionError(name)

    # --- XRAM image -----------------------------------------------------------
    xram = bytearray()
    xram += b"".join(bytes(pal[i]) + b"\0" for i in range(256))
    room_x = []
    for room in rooms:
        room_x.append(len(xram))
        xram += bytes(len(room[2]))
    while len(xram) % 8:
        xram.append(0)
    # subsectors
    ss_addr = []
    for ss in m.subsectors:
        while len(xram) % 8:
            xram.append(0)
        ss_addr.append(len(xram))
        first = m.segs[ss.first]
        ld = m.lines[first.line]
        sec = m.sides[ld.right if first.side == 0 else ld.left].sector
        xram += bytes([sec, 0])
        for k in range(ss.count):
            xram += segs_out[ss.first + k]
        assert ss.count < 256
    assert len(xram) < 8 * 65536, "subsector records past 512 KB"
    # collision grid: 256 cells a row, GRID units each; a cell holds the
    # sector its centre is in, or $FF where a wall is too close to stand
    while len(xram) % 256:
        xram.append(0)
    grid_x = len(xram)
    xs = [v.x for v in m.vertices]
    ys = [v.y for v in m.vertices]
    gox, goy = min(xs) & ~15, min(ys) & ~15
    gsh = 4
    while (max(xs) - gox) >> gsh >= 256:
        gsh += 1
    gw, gh = 256, ((max(ys) - goy) >> gsh) + 1
    xram += grid(m, gox, goy, gsh, gw, gh)
    # textures
    while len(xram) % 256:
        xram.append(0)
    tex_info = {}
    for n in names:
        w2, h2, collen, cols = base[n]
        addr = len(xram)
        for lev in levels:
            cm = cmaps[lev]
            for c in cols:
                col = bytes(cm[v] for v in c)
                if remap is not None:
                    col = col.replace(bytes([trans]), bytes([remap]))
                xram += col
        tex_info[n] = dict(addr=addr, stride=w2 * collen, collen=collen, wmask=w2 - 1, h2=h2, H=tsize[n][1])
        assert w2 & (w2 - 1) == 0, f"{n}: width {tsize[n][0]} not a power of two"

    # --- RAM contents -----------------------------------------------------------
    for name, b in tabs:
        put(name, b)
    soa = {k: [] for k in sect_names}
    skycol = None
    for i, s in enumerate(m.sectors):
        soa["fl_lo"].append(s.floor & 255)
        soa["fl_hi"].append((s.floor >> 8) & 255)
        soa["ce_lo"].append(s.ceil & 255)
        soa["ce_hi"].append((s.ceil >> 8) & 255)
        soa["sec_light"].append(min(15, s.light >> 4))
        soa["sec_fcol"].append(flat_colour(s.floorpic, s.light, False))
        cc = flat_colour(s.ceilpic, s.light, True)
        if cc is None:
            if skycol is None:
                skycol = nearest(pal, (88, 96, 120))
            cc = skycol
        soa["sec_ccol"].append(cc)
        soa["sec_flags"].append(1 if sky[i] else 0)
    for k, v in soa.items():
        put(k, bytes(v))
    tsoa = {k: [0] for k in tex_names}
    for n in names:
        t = tex_info[n]
        for k, v in (("tx_a", t["addr"]), ("tx_s", t["stride"])):
            tsoa[k + "0"].append(v & 255)
            tsoa[k + "1"].append((v >> 8) & 255)
            tsoa[k + "2"].append((v >> 16) & 255)
        tsoa["tx_l0"].append(t["collen"] & 255)
        tsoa["tx_l1"].append(t["collen"] >> 8)
        tsoa["tx_wmask"].append(t["wmask"])
        tsoa["tx_h0"].append(t["h2"] & 255)
        tsoa["tx_h1"].append(t["h2"] >> 8)
        tsoa["tx_H0"].append(t["H"] & 255)
        tsoa["tx_H1"].append(t["H"] >> 8)
    for k, v in tsoa.items():
        put(k, bytes(v))
    xs = [v.x for v in m.vertices]
    ys = [v.y for v in m.vertices]
    origin = (min(xs) & ~15, min(ys) & ~15)
    shift = 4
    while ((max(max(xs) - origin[0], max(ys) - origin[1]) + (1 << shift)) >> shift) > 255:
        shift += 1
    node_base = syms["nodes"]
    nb = bytearray()
    for nd in m.nodes:
        ch, ns = [], []
        for c in (nd.right, nd.left):
            if c & wadlib.NF_SUBSECTOR:
                k = c & 0x7FFF
                ch.append(ss_addr[k] >> 3)
                ns.append(m.subsectors[k].count)
            else:
                ch.append(node_base + c * NODEREC)
                ns.append(0)
        nb += node_record(nd, ch, ns, origin, shift)
    put("nodes", nb)
    for room, x in zip(rooms, room_x):
        xram[x:x + len(room[2])] = room[2]
    ram_parts = [(x, room[0], len(room[2])) for room, x in zip(rooms, room_x)]
    ram_len = sum(len(r[2]) for r in rooms)

    start = next(t for t in m.things if t.type == 1)
    info = dict(map=mapname, ram_parts=ram_parts, ram_len=ram_len, syms=syms,
                root=node_base + (len(m.nodes) - 1) * NODEREC,
                start=[start.x, start.y, (start.angle * 65536 // 360) & 0xFFFF],
                nshades=nshades, levels=levels, trans=trans, remapped=remap is not None,
                origin=list(origin), bbshift=shift, nsect=nsect, ntex=ntex,
                grid_x=grid_x, grid_org=[gox, goy], grid_shift=gsh, grid_h=gh,
                nnodes=len(m.nodes), nsegs=len(m.segs), nssec=len(m.subsectors),
                tex_bytes_one_shade=one, xram_len=len(xram), viewz=VIEWZ,
                textures={n: dict(id=tid[n], **tex_info[n]) for n in names})
    return bytes(xram), info


def write_inc(info, path):
    s = info["syms"]
    lines = ["; dume_map.inc - generated by tools/dume_conv.py: the converted map's",
             f"; addresses and constants ({info['map']})", ""]
    for k, (x, c, n) in enumerate(info["ram_parts"]):
        lines += [f"MAP_RAM{k}_X    = ${x:06X}     ; XRAM offset (from DUME_DATA) of RAM part {k}",
                  f"MAP_RAM{k}_C64  = ${c:04X}",
                  f"MAP_RAM{k}_LEN  = {n}"]
    lines += [
              f"MAP_ROOT      = ${info['root']:04X}       ; the root node",
              f"MAP_START_X   = {info['start'][0]}",
              f"MAP_START_Y   = {info['start'][1]}",
              f"MAP_START_ANG = ${info['start'][2]:04X}",
              f"MAP_SHADES    = {info['nshades']}",
              f"MAP_TRANS     = {info['trans']}       ; a palette entry no texture uses",
              f"MAP_ORG_X     = {info['origin'][0]}",
              f"MAP_ORG_Y     = {info['origin'][1]}",
              f"MAP_BBSHIFT   = {info['bbshift']}",
              f"MAP_NSECT     = {info['nsect']}",
              f"MAP_NTEX      = {info['ntex']}",
              f"VIEWZ_EYE     = {info['viewz']}",
              f"GRID_X        = ${info['grid_x']:06X}     ; collision grid, 256 cells a row",
              f"GRID_ORG_X    = {info['grid_org'][0]}",
              f"GRID_ORG_Y    = {info['grid_org'][1]}",
              f"GRID_SHIFT    = {info['grid_shift']}",
              f"GRID_H        = {info['grid_h']}",
              f"LG_20480      = {LG(20480)}       ; log2 constants, 1024ths",
              f"LG_SCALE      = {LG(160 * 16 * 4096)}",
              f"LG_10430      = {LG(10430)}", ""]
    for k, v in s.items():
        lines.append(f"{k:<13} = ${v:04X}")
    open(path, "w", newline="\n").write("\n".join(lines) + "\n")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("wad")
    ap.add_argument("map")
    ap.add_argument("out")
    ap.add_argument("--budget", type=int, default=1700 * 1024, help="XRAM bytes the data may use")
    args = ap.parse_args()
    xram, info = convert(args.wad, args.map.upper(), args.budget)
    os.makedirs(os.path.join(args.out, "dume"), exist_ok=True)
    open(os.path.join(args.out, "dume_xram.bin"), "wb").write(xram)
    json.dump(info, open(os.path.join(args.out, "dume_map.json"), "w"), indent=1)
    write_inc(info, os.path.join(args.out, "dume", "dume_map.inc"))
    print(f"{info['map']}: {info['nnodes']} nodes, {info['nssec']} subsectors, {info['nsegs']} segs, "
          f"{info['ntex']} textures x {info['nshades']} shades ({info['tex_bytes_one_shade']} bytes a shade); "
          f"RAM image {info['ram_len']} bytes; XRAM {info['xram_len']} bytes; transparent {info['trans']}"
          f"{' (one colour remapped)' if info['remapped'] else ''}")


if __name__ == "__main__":
    main()
