#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""wad - read maps, textures, flats and palettes from a WAD file.

A WAD is the archive format of the free Freedoom game data (and of the
id Tech 1 engine generally).  This module reads only what the Dume demo's
converter needs (tools/dume_conv.py): map lumps, composite wall textures
(TEXTURE1/TEXTURE2 + PNAMES + patches), flats, PLAYPAL and COLORMAP.

  python wad.py FILE.wad [MAP]     a summary of the WAD, or of one map
"""

import struct
import sys
from collections import namedtuple

Vertex = namedtuple("Vertex", "x y")
Linedef = namedtuple("Linedef", "v1 v2 flags special tag right left")
Sidedef = namedtuple("Sidedef", "xoff yoff upper lower middle sector")
Seg = namedtuple("Seg", "v1 v2 angle line side offset")
Subsector = namedtuple("Subsector", "count first")
Node = namedtuple("Node", "x y dx dy rbox lbox right left")   # box: top bottom left right
Sector = namedtuple("Sector", "floor ceil floorpic ceilpic light special tag")
Thing = namedtuple("Thing", "x y angle type flags")

ML_TWOSIDED = 4
ML_DONTPEGTOP = 8
ML_DONTPEGBOTTOM = 16
NF_SUBSECTOR = 0x8000


def _name(b):
    return b.split(b"\0", 1)[0].decode("latin1").upper()


def _records(data, fmt):
    size = struct.calcsize(fmt)
    return [struct.unpack_from(fmt, data, i) for i in range(0, len(data) - size + 1, size)]


class Map:
    pass


class Wad:
    def __init__(self, path):
        self.data = open(path, "rb").read()
        kind, n, off = struct.unpack_from("<4sii", self.data, 0)
        if kind not in (b"IWAD", b"PWAD"):
            raise ValueError(f"{path}: not a WAD")
        self.lumps = []
        for i in range(n):
            pos, size, name = struct.unpack_from("<ii8s", self.data, off + 16 * i)
            self.lumps.append((_name(name), pos, size))
        self._patches = None
        self._textures = None

    def index(self, name, start=0):
        for i in range(start, len(self.lumps)):
            if self.lumps[i][0] == name:
                return i
        raise KeyError(name)

    def last(self, name):
        for i in range(len(self.lumps) - 1, -1, -1):
            if self.lumps[i][0] == name:
                return i
        raise KeyError(name)

    def lump(self, i):
        _, pos, size = self.lumps[i]
        return self.data[pos:pos + size]

    def has(self, name):
        return any(l[0] == name for l in self.lumps)

    def between(self, start_names, end_names):
        """{name: lump index} for the lumps between marker pairs (later wins)."""
        out = {}
        inside = False
        for i, (name, _, size) in enumerate(self.lumps):
            if name in start_names:
                inside = True
            elif name in end_names:
                inside = False
            elif inside and size:
                out[name] = i
        return out

    # --- maps ---------------------------------------------------------------
    def map(self, name):
        m = self.index(name)
        lump = {self.lumps[m + k][0]: self.lump(m + k) for k in range(1, 11)}
        mp = Map()
        mp.name = name
        mp.things = [Thing(*r) for r in _records(lump["THINGS"], "<5h")]
        mp.lines = [Linedef(*r) for r in _records(lump["LINEDEFS"], "<7H")]
        mp.sides = [Sidedef(x, y, _name(u), _name(lo), _name(mi), s)
                    for x, y, u, lo, mi, s in _records(lump["SIDEDEFS"], "<hh8s8s8sH")]
        mp.vertices = [Vertex(*r) for r in _records(lump["VERTEXES"], "<hh")]
        mp.segs = [Seg(v1, v2, a & 0xFFFF, l, s, o)
                   for v1, v2, a, l, s, o in _records(lump["SEGS"], "<HHhHhh")]
        mp.subsectors = [Subsector(*r) for r in _records(lump["SSECTORS"], "<HH")]
        mp.nodes = [Node(r[0], r[1], r[2], r[3], r[4:8], r[8:12], r[12], r[13])
                    for r in _records(lump["NODES"], "<4h4h4hHH")]
        mp.sectors = [Sector(f, c, _name(fp), _name(cp), l, sp, t)
                      for f, c, fp, cp, l, sp, t in _records(lump["SECTORS"], "<hh8s8shhh")]
        return mp

    # --- colours ------------------------------------------------------------
    def palette(self):
        p = self.lump(self.index("PLAYPAL"))
        return [tuple(p[3 * i:3 * i + 3]) for i in range(256)]

    def colormaps(self):
        c = self.lump(self.index("COLORMAP"))
        return [list(c[256 * k:256 * k + 256]) for k in range(len(c) // 256)]

    # --- pictures -----------------------------------------------------------
    def picture(self, i):
        """A patch-format picture: (width, height, columns), each column a
        list of (row, byte) for the opaque pixels."""
        d = self.lump(i)
        w, h, _, _ = struct.unpack_from("<HHhh", d, 0)
        cols = []
        for x in range(w):
            p = struct.unpack_from("<I", d, 8 + 4 * x)[0]
            col, top = [], -1
            while d[p] != 0xFF:
                delta = d[p]
                top = top + delta if delta <= top else delta     # tall patches
                n = d[p + 1]
                col += [(top + k, d[p + 3 + k]) for k in range(n)]
                p += n + 4
            cols.append(col)
        return w, h, cols

    def textures(self):
        """{name: (width, height, rows)}: composite wall textures, rows of
        palette indices (None where no patch covers a pixel)."""
        if self._textures is not None:
            return self._textures
        pn = self.lump(self.index("PNAMES"))
        names = [_name(pn[4 + 8 * k:12 + 8 * k]) for k in range(struct.unpack_from("<i", pn, 0)[0])]
        patches = self.between({"P_START", "PP_START"}, {"P_END", "PP_END"})
        self._defs = {}
        for tl in ("TEXTURE1", "TEXTURE2"):
            if not self.has(tl):
                continue
            d = self.lump(self.index(tl))
            n = struct.unpack_from("<i", d, 0)[0]
            for o in struct.unpack_from(f"<{n}i", d, 4):
                tname, _, w, h, _, np_ = struct.unpack_from("<8siHHiH", d, o)
                parts = [struct.unpack_from("<hhHhh", d, o + 22 + 10 * k)[:3] for k in range(np_)]
                self._defs[_name(tname)] = (w, h, [(x, y, names[p]) for x, y, p in parts])
        self._patch_lumps = patches
        self._textures = {}
        return self._textures

    def texture(self, name):
        self.textures()
        if name in self._textures:
            return self._textures[name]
        w, h, parts = self._defs[name]
        rows = [[None] * w for _ in range(h)]
        for ox, oy, pname in parts:
            i = self._patch_lumps.get(pname)
            if i is None:
                i = self.last(pname)
            pw, ph, cols = self.picture(i)
            for x in range(pw):
                tx = ox + x
                if 0 <= tx < w:
                    for y, c in cols[x]:
                        ty = oy + y
                        if 0 <= ty < h:
                            rows[ty][tx] = c
        self._textures[name] = (w, h, rows)
        return self._textures[name]

    def texture_size(self, name):
        self.textures()
        w, h, _ = self._defs[name]
        return w, h

    def flat(self, name):
        flats = self.between({"F_START", "FF_START"}, {"F_END", "FF_END"})
        return self.lump(flats[name])


def main():
    w = Wad(sys.argv[1])
    if len(sys.argv) < 3:
        maps = [l[0] for l in w.lumps if len(l[0]) == 4 and l[0][0] == "E" and l[0][2] == "M"
                or l[0].startswith("MAP") and len(l[0]) == 5]
        print(f"{len(w.lumps)} lumps; maps: {' '.join(maps)}")
        return
    m = w.map(sys.argv[2])
    print(f"{m.name}: {len(m.vertices)} vertices, {len(m.lines)} lines, {len(m.sides)} sides, "
          f"{len(m.segs)} segs, {len(m.subsectors)} subsectors, {len(m.nodes)} nodes, "
          f"{len(m.sectors)} sectors, {len(m.things)} things")
    xs = [v.x for v in m.vertices]
    ys = [v.y for v in m.vertices]
    print(f"extent x {min(xs)}..{max(xs)}, y {min(ys)}..{max(ys)}")
    used = sorted({t for s in m.sides for t in (s.upper, s.lower, s.middle) if t != "-"})
    sizes = {t: w.texture_size(t) for t in used}
    print(f"{len(used)} textures, {sum(a * b for a, b in sizes.values())} texels")


if __name__ == "__main__":
    main()
