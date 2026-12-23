#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""vid2vicx.py - turn a frame sequence and SID music into a VIC-X video image.

  python vid2vicx.py FRAMEDIR MUSIC.BIN -o OUT [--mode lores8|bitmap2]
                     [--ntsc FRAMEDIR MUSIC.BIN]
                     [--frames N] [--disk-budget BYTES] [--preview PNG]

FRAMEDIR holds frame0000.png, frame0001.png, ... (any size; scaled to fit),
25 a second.  MUSIC.BIN is a SID register stream: the 25 registers
($D400-$D418) once a PAL frame, 32 bytes each, two per video frame
(tools/gen_video.py writes one).  The result is OUT.bin, an XRAM image for demos/video.s, and
OUT.json with its numbers.  With --disk-budget, also OUT_disk.bin: the
first frames that fit in that many bytes once packed for the disk loader
(tools/lzpack.py in 8 KB blocks), for a demo loaded from a floppy image.

With --ntsc the image holds a second cut of the clip after the first, for
NTSC machines: frames 30 a second and a stream of 60 a second, one per
NTSC frame (gen_video.py --fps 30).  It is a whole clip of its own (header,
palette, index, frames, music) on a page boundary; the first header names
its page, and the player takes it on an NTSC machine, so the pictures
change every second frame there as they do on PAL.  The disk cut holds
the first clip only.

Modes:
  lores8   160x100 in 256 colours (one palette for the clip, entries 16-255),
           double-width pixels and every line shown twice: 320x200 on screen
  bitmap2  320x200 at 2 bits a pixel (v3, X2): four shades of one tint with
           a 4x4 ordered dither

Every frame is a DMA list (32-byte descriptors, run from VRAM by one
DMA_CMD write): copies of the rectangles that changed since the frame
before, from XRAM into a decode buffer in VRAM; fills where a changed
rectangle is one colour; then one or two copies from the decode buffer into
the hidden display buffer (doubling the lines for lores8).  The CPU only
copies the list into VRAM and starts it.  A frame whose changes would cost
more than the whole picture is sent whole (one copy).

XRAM layout of a clip (8 KB pages; window 1 reads the header and the
index; the first clip starts at $000000, the NTSC cut after it):
  +$000000 header (see build() below), palette at +$000100 (256 x R G B 0)
  +$002000 index: per frame the list's XRAM address (3 bytes) and its
           number of descriptors (1 byte)
  ...      frames: list, then the bytes its copies read
  ...      the music, on a page boundary: the stream, MPF bytes (two
           stream frames) per video frame, then a page of silence

Header: +0 "VXVD", +4 frames, +6 layer mode, +7 palette bank, +8 stride,
+10 the CAP_FEAT2 features the mode needs, +11 the index's page and +12 the
music's page (both counted from the header's page), +14 MPF, +16 first
palette entry and +17 entries to load, +18 stream frames a second (0 in
older images: 50), +20 the page of the NTSC cut's header (0: none).

The player writes one stream frame to the SID from a CIA 2 timer NMI: for
a stream of 50 a second every 19656 cycles on PAL (once a frame) and 20436
on NTSC, for one of 60 a second every 17095 cycles on NTSC (once a frame)
and 16421 on PAL.  It shows video frame k once the music has reached it,
so picture and sound stay together.
"""

import argparse
import json
import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import lzpack  # noqa: E402

FPS = 25
NTSC_FPS = 30                   # the NTSC cut
MREC = 32                       # bytes per stream frame (25 SID registers, then 7 spare)
MPF = 2 * MREC                  # stream bytes per video frame
PAGE = 8192

# VRAM layout (demos/video.s uses the same)
BUF = (0x00000, 0x08000)        # display buffers, frame k is decoded into BUF[k & 1]
DEC = 0x10000                   # decode buffer (16000 bytes)
LISTBUF = 0x14000               # the running list (up to 255 x 32 bytes)
MAXDESC = 255

INDEX = 0x2000
PALETTE = 0x100
HDR_MAGIC = b"VXVD"

# DMA descriptor fields (include/vicx.inc)
OP_COPY, OP_FILL, OP_END = 0, 1, 0xFF
SRC_XRAM, SRC_VRAM, DST_VRAM, TWO_D = 0x02, 0x01, 0x04, 0x10

# Layer mode bytes (include/vicx.inc)
LMODE_BITMAP8, LMODE_DOUBLE, LMODE_BITMAP2 = 0x03, 0x08, 0x20
FEAT2_BITMAP2 = 0x02

BAYER4 = np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]) / 16.0


def desc(op, flags, src=0, dst=0, w=0, h=0, ss=0, ds=0, fill=0):
    d = bytearray(32)
    d[0], d[1] = op, flags
    d[2:6] = src.to_bytes(4, "little")
    d[6:10] = dst.to_bytes(4, "little")
    d[10:12] = w.to_bytes(2, "little")
    d[12:14] = h.to_bytes(2, "little")
    d[14:16] = (ss & 0xFFFF).to_bytes(2, "little")
    d[16:18] = (ds & 0xFFFF).to_bytes(2, "little")
    d[18] = fill
    d[20] = 0xFF
    return bytes(d)


# --- modes --------------------------------------------------------------------

class Lores8:
    name = "lores8"
    rows, cols, band = 100, 160, 4             # decode buffer: 160 bytes x 100 rows
    lmode = LMODE_BITMAP8 | LMODE_DOUBLE
    stride = 160
    palbank = 0
    feat2 = 0
    bar = 4                                    # top rows kept black: the text row

    def __init__(self, sample_frames):
        # one palette for the clip: black (entry 16) and 239 colours from a
        # mosaic of frames spread over it
        tiles = [f.resize((160, 100), Image.BOX) for f in sample_frames]
        cols = 8
        mos = Image.new("RGB", (160 * cols, 100 * ((len(tiles) + cols - 1) // cols)))
        for i, t in enumerate(tiles):
            mos.paste(t, ((i % cols) * 160, (i // cols) * 100))
        q = mos.quantize(colors=239, method=Image.Quantize.MEDIANCUT, kmeans=2)
        pal = [0, 0, 0] + q.getpalette()[:239 * 3]
        self.rgb = np.array(pal, dtype=np.uint8).reshape(-1, 3)        # entries 16-255
        self.palimg = Image.new("P", (1, 1))
        self.palimg.putpalette(pal + [0, 0, 0] * (256 - 240))

    def palette(self):
        out = bytearray(1024)
        for k, (r, g, b) in enumerate(self.rgb):
            out[(16 + k) * 4:(16 + k) * 4 + 3] = bytes((r, g, b))
        return bytes(out)

    def convert(self, img):
        small = img.convert("RGB").resize((160, 100), Image.BOX)
        idx = np.array(small.quantize(palette=self.palimg, dither=Image.Dither.NONE), dtype=np.uint8)
        idx = np.minimum(idx, 239) + 16
        idx[:self.bar] = 16
        return idx

    def expand(self, k):
        b = BUF[k & 1]
        return [desc(OP_COPY, SRC_VRAM | DST_VRAM | TWO_D, DEC, b, 160, 100, 160, 320),
                desc(OP_COPY, SRC_VRAM | DST_VRAM | TWO_D, DEC, b + 160, 160, 100, 160, 320)]

    def show(self, dec):
        """What the screen shows (320x200 RGB) for a decode buffer."""
        rgb = self.rgb[dec.astype(int) - 16]
        return np.repeat(np.repeat(rgb, 2, axis=0), 2, axis=1)


class Bitmap2:
    name = "bitmap2"
    rows, cols, band = 200, 80, 8              # 80 bytes (320 pixels) x 200 rows
    lmode = LMODE_BITMAP2
    stride = 80
    palbank = 0x01                             # bank 1, group 0: entries 16-19
    feat2 = FEAT2_BITMAP2
    bar = 8

    TINT = [(0, 0, 0), (86, 52, 70), (190, 128, 104), (255, 232, 196)]

    def __init__(self, sample_frames):
        self.rgb = np.array(self.TINT, dtype=np.uint8)

    def palette(self):
        out = bytearray(1024)
        for k, (r, g, b) in enumerate(self.TINT):
            out[(16 + k) * 4:(16 + k) * 4 + 3] = bytes((r, g, b))
        return bytes(out)

    def convert(self, img):
        a = np.asarray(img.convert("RGB").resize((320, 200), Image.LANCZOS), dtype=float) / 255
        y = a @ np.array([0.299, 0.587, 0.114])
        y = np.clip((y - 0.08) / 0.84, 0, 1) ** 0.9 * 3          # 0-3, a little contrast
        thr = np.tile(BAYER4, (50, 80))
        p = np.clip(np.floor(y + thr), 0, 3).astype(np.uint8)
        p[:self.bar] = 0
        q = p.reshape(200, 80, 4)
        return (q[..., 0] << 6 | q[..., 1] << 4 | q[..., 2] << 2 | q[..., 3]).astype(np.uint8)

    def expand(self, k):
        return [desc(OP_COPY, SRC_VRAM | DST_VRAM, DEC, BUF[k & 1], 16000)]

    def show(self, dec):
        p = np.stack([(dec >> s) & 3 for s in (6, 4, 2, 0)], axis=-1).reshape(200, 320)
        return self.rgb[p]


MODES = {"lores8": Lores8, "bitmap2": Bitmap2}


# --- frames -------------------------------------------------------------------

def rects(cur, prev, band):
    """Rectangles (y0, y1, x0, x1) that cover every byte of cur that differs
    from prev: changed columns per band of rows, runs closer than a
    descriptor's cost merged, and equal runs in consecutive bands joined."""
    rows, cols = cur.shape
    changed = cur != prev
    out, open_ = [], {}
    for y0 in range(0, rows, band):
        y1 = min(rows, y0 + band)
        mask = changed[y0:y1].any(axis=0)
        xs = np.flatnonzero(mask)
        runs = []
        if len(xs):
            start = last = xs[0]
            for x in xs[1:]:
                if (x - last - 1) * (y1 - y0) > 32:   # a gap costs more than a descriptor
                    runs.append((start, last + 1))
                    start = x
                last = x
            runs.append((start, last + 1))
        nxt = {}
        for r in runs:
            if r in open_:
                rect = open_.pop(r)
                rect[1] = y1
            else:
                rect = [y0, y1, r[0], r[1]]
                out.append(rect)
            nxt[r] = rect
        open_ = nxt
    return [tuple(int(v) for v in r) for r in out]


def encode_frame(cur, prev, mode, k):
    """(descriptors, data) for frame k, data addresses relative to the
    data's start (fixed up by the caller); and whether it is whole."""
    rows, cols = cur.shape
    raw = rows * cols
    ops = None
    if prev is not None:
        ops, data = [], bytearray()
        for (y0, y1, x0, x1) in rects(cur, prev, mode.band):
            blk = cur[y0:y1, x0:x1]
            dst = DEC + y0 * cols + x0
            if (blk == blk.flat[0]).all():
                ops.append(("fill", dst, x1 - x0, y1 - y0, int(blk.flat[0])))
            else:
                ops.append(("copy", len(data), dst, x1 - x0, y1 - y0))
                data += blk.tobytes()
        cost = 32 * len(ops) + len(data)
        if cost >= raw - 64 or len(ops) + 4 > MAXDESC:
            ops = None
    if ops is None:
        ops, data = [("copy", 0, DEC, raw, 0)], bytearray(cur.tobytes())
    return ops, bytes(data)


def build(frames, music, mode, nframes, fps=FPS, origin=0):
    """The XRAM image for the first nframes frames (a list of decode-buffer
    arrays) and the music (a SID register stream), for a clip of `fps'
    pictures a second that sits at XRAM address `origin' (a page boundary).
    Returns (image, stats)."""
    assert origin % PAGE == 0
    img = bytearray(PAGE)                           # header and palette
    idx_pages = (nframes * 4 + PAGE - 1) // PAGE
    index = bytearray(idx_pages * PAGE)
    body = bytearray()
    base = origin + INDEX + idx_pages * PAGE
    stats = dict(whole=0, delta=0, descs=0, data=0, lists=0, sizes=[])
    prev = None
    for k in range(nframes):
        cur = frames[k]
        ops, data = encode_frame(cur, prev, mode, k)
        tail = mode.expand(k)
        n = len(ops) + len(tail) + 1
        at = base + len(body)
        dstart = at + n * 32
        lst = bytearray()
        for o in ops:
            if o[0] == "fill":
                _, dst, w, h, v = o
                lst += desc(OP_FILL, DST_VRAM | TWO_D, 0, dst, w, h, 0, mode.cols, v)
            elif o[4] == 0:                         # the whole picture
                _, off, dst, length, _ = o
                lst += desc(OP_COPY, SRC_XRAM | DST_VRAM, dstart + off, dst, length)
            else:
                _, off, dst, w, h = o
                lst += desc(OP_COPY, SRC_XRAM | DST_VRAM | TWO_D, dstart + off, dst, w, h, w, mode.cols)
        for t in tail:
            lst += t
        lst += bytes([OP_END]) + bytes(31)
        assert len(lst) == n * 32 and n <= MAXDESC
        body += lst + data
        index[k * 4:k * 4 + 4] = at.to_bytes(3, "little") + bytes([n])
        stats["whole" if ops and ops[0][1:] == (0, DEC, cur.size, 0) else "delta"] += 1
        stats["descs"] += n
        stats["data"] += len(data)
        stats["lists"] += n * 32
        stats["sizes"].append(n * 32 + len(data))
        prev = cur
    img += index + body
    img += bytes(-len(img) % PAGE)
    audio_at = len(img)
    snd = bytearray(nframes * MPF + PAGE)           # after the clip: silence
    m = min(len(music), nframes * MPF)
    snd[:m] = music[:m]
    # the clip loops: its last stream frames (40 ms: two at 50 a second)
    # turn every gate off with ADSR 0 (a hard restart), or the notes at the
    # start would not sound again: a gate that is already on does not start
    # a note
    ticks = 2 * fps
    for k in range(max(0, m // MREC - math.ceil(0.04 * ticks)), m // MREC):
        for v in range(3):
            r = k * MREC + 7 * v
            snd[r + 4] &= 0xFE
            snd[r + 5] = snd[r + 6] = 0
    img += snd

    hdr = bytearray(64)
    hdr[0:4] = HDR_MAGIC
    hdr[4:6] = nframes.to_bytes(2, "little")
    hdr[6] = mode.lmode
    hdr[7] = mode.palbank
    hdr[8:10] = mode.stride.to_bytes(2, "little")
    hdr[10] = mode.feat2
    hdr[11] = INDEX // PAGE
    hdr[12:14] = (audio_at // PAGE).to_bytes(2, "little")
    hdr[14:16] = MPF.to_bytes(2, "little")
    hdr[16] = 16                                    # first palette entry to load
    hdr[17] = 240                                   # entries
    hdr[18] = ticks                                 # stream frames a second
    img[0:64] = hdr
    img[PALETTE:PALETTE + 1024] = mode.palette()
    stats.update(frames=nframes, bytes=len(img), audio_at=audio_at, audio=len(snd))
    return bytes(img), stats


def join(first, ntsc):
    """The image of two clips: `first', then the NTSC cut (built with
    origin len(first)), its page noted in the first header."""
    assert len(first) % PAGE == 0
    out = bytearray(first + ntsc)
    out[20:22] = (len(first) // PAGE).to_bytes(2, "little")
    return bytes(out)


def simulate(image, mode, nframes, want, origin=0):
    """Run the lists of the clip at `origin' as the DMA engine would
    (copies and fills only) and return the decode buffer after each frame
    in `want'."""
    vram = np.zeros(0x20000, dtype=np.uint8)
    out = {}
    for k in range(nframes):
        e = image[origin + INDEX + 4 * k:origin + INDEX + 4 * k + 4]
        at, n = int.from_bytes(e[:3], "little"), e[3]
        for j in range(n):
            d = image[at + 32 * j:at + 32 * j + 32]
            if d[0] == OP_END:
                break
            flags = d[1]
            src, dst = int.from_bytes(d[2:6], "little"), int.from_bytes(d[6:10], "little")
            w, h = int.from_bytes(d[10:12], "little"), int.from_bytes(d[12:14], "little")
            ss, ds = int.from_bytes(d[14:16], "little"), int.from_bytes(d[16:18], "little")
            if not flags & TWO_D:
                h, ss, ds = 1, 0, 0
            for r in range(h):
                t = dst + r * ds
                if d[0] == OP_FILL:
                    vram[t:t + w] = d[18]
                elif flags & 3 == SRC_XRAM:
                    s = src + r * ss
                    vram[t:t + w] = np.frombuffer(image[s:s + w], dtype=np.uint8)
                else:
                    s = src + r * ss
                    vram[t:t + w] = vram[s:s + w].copy()
        if k in want:
            out[k] = vram[DEC:DEC + mode.rows * mode.cols].reshape(mode.rows, mode.cols).copy()
    return out


# --- main ---------------------------------------------------------------------

def packed_size(data):
    return sum(7 + len(lzpack.pack(data[a:a + PAGE])) for a in range(0, len(data), PAGE)) + 4


def load(framedir, music, modename, limit):
    """(mode, frames as decode-buffer arrays, the stream) for a folder of
    frames and its music; `limit' frames at most."""
    files = sorted(framedir.glob("frame*.png"))
    if limit:
        files = files[:limit]
    files = files[:len(files) & ~1]                 # an even count: buffers alternate over the loop
    if not files:
        raise SystemExit(f"{framedir}: no frame*.png")
    nf = len(files)
    sample = [Image.open(files[i]) for i in range(0, nf, max(1, nf // 48))]
    mode = MODES[modename](sample)
    frames = [mode.convert(Image.open(f)) for f in files]
    stream = music.read_bytes()
    if len(stream) % MREC:
        raise SystemExit(f"{music}: not whole {MREC}-byte stream frames")
    return mode, frames, stream


def check(image, mode, frames, origin=0):
    """The lists rebuild every frame exactly; returns the decoded frames."""
    nf = len(frames)
    sim = simulate(image, mode, nf, set(range(nf)), origin)
    bad = [k for k in range(nf) if not np.array_equal(sim[k], frames[k])]
    if bad:
        raise SystemExit(f"decoding differs at frames {bad[:10]}")
    return sim


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("framedir", type=Path)
    ap.add_argument("music", type=Path)
    ap.add_argument("-o", "--out", type=Path, required=True)
    ap.add_argument("--mode", choices=MODES, default="lores8")
    ap.add_argument("--ntsc", nargs=2, type=Path, metavar=("FRAMEDIR", "MUSIC"),
                    help="a second cut for NTSC machines: frames 30 a second, a stream of 60 a second")
    ap.add_argument("--frames", type=int, help="use only the first N frames")
    ap.add_argument("--disk-budget", type=int, help="also write OUT_disk.bin, packed to at most this")
    ap.add_argument("--preview", type=Path, help="write a PNG of decoded frames")
    ap.add_argument("--max-bytes", type=int, default=16 * 1024 * 1024 - PAGE,
                    help="XRAM the image may use (default 16 MB less a page)")
    args = ap.parse_args()

    mode, frames, music = load(args.framedir, args.music, args.mode, args.frames)
    nf = len(frames)
    image, stats = build(frames, music, mode, nf)
    ntsc = None
    if args.ntsc:
        # the same length in seconds as the first clip
        nmode, nframes, nmusic = load(args.ntsc[0], args.ntsc[1], args.mode,
                                      args.frames and args.frames * NTSC_FPS // FPS)
        image += bytes(-len(image) % PAGE)          # the NTSC cut starts on a page
        nimage, nstats = build(nframes, nmusic, nmode, len(nframes), NTSC_FPS, len(image))
        ntsc = (len(image), nmode, nframes, nstats)
        image = join(image, nimage)
    if len(image) > args.max_bytes:
        raise SystemExit(f"{len(image)} bytes: more than {args.max_bytes}; use --frames")

    # check: the lists rebuild every frame exactly
    sim = check(image, mode, frames)
    if ntsc:
        check(image, ntsc[1], ntsc[2], ntsc[0])

    args.out.parent.mkdir(parents=True, exist_ok=True)
    Path(f"{args.out}.bin").write_bytes(image)

    def numbers(st, mode, fps):
        sizes = st.pop("sizes")
        n, secs = st["frames"], st["frames"] / fps
        return dict(st, mode=mode.name, fps=fps, seconds=secs,
                    bytes_per_frame=round(sum(sizes) / n), max_frame=max(sizes),
                    bytes_per_second=round(st["bytes"] / secs),
                    raw_frame=mode.rows * mode.cols,
                    seconds_in_16mb=round((16 * 1024 * 1024 - 2 * PAGE) / (st["bytes"] / secs), 1))

    info = numbers(stats, mode, FPS)
    if ntsc:
        info["ntsc"] = dict(numbers(ntsc[3], ntsc[1], NTSC_FPS), origin=ntsc[0])
        info["total_bytes"] = len(image)

    if args.disk_budget:
        # the most frames whose image packs into the budget
        lo, hi = 2, nf
        best = None
        while lo <= hi:
            mid = (lo + hi) // 2 & ~1
            if mid < lo:
                mid = lo
            img, _ = build(frames, music, mode, mid)
            p = packed_size(img)
            if p <= args.disk_budget:
                best = (mid, img, p)
                lo = mid + 2
            else:
                hi = mid - 2
        if best is None:
            raise SystemExit("not even two frames fit the disk budget")
        n, img, p = best
        Path(f"{args.out}_disk.bin").write_bytes(img)
        info.update(disk_frames=n, disk_seconds=n / FPS, disk_bytes=len(img), disk_packed=p)

    Path(f"{args.out}.json").write_text(json.dumps(info, indent=1) + "\n", newline="\n")
    if args.preview:
        want = [k for k in (1, nf // 5, 2 * nf // 5, 3 * nf // 5) if k < nf]
        sh = Image.new("RGB", (640, 200 * ((len(want) + 1) // 2)))
        for i, k in enumerate(want):
            sh.paste(Image.fromarray(mode.show(sim[k])), ((i % 2) * 320, (i // 2) * 200))
        sh.save(args.preview)
    print(json.dumps(info))


if __name__ == "__main__":
    main()
