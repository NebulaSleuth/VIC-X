#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""vid2vicx.py - turn a frame sequence and a WAV into a VIC-X video image.

  python vid2vicx.py FRAMEDIR SOUND.WAV -o OUT [--mode lores8|bitmap2]
                     [--frames N] [--disk-budget BYTES] [--preview PNG]

FRAMEDIR holds frame0000.png, frame0001.png, ... (any size; scaled to fit),
25 a second.  The result is OUT.bin, an XRAM image for demos/video.s, and
OUT.json with its numbers.  With --disk-budget, also OUT_disk.bin: the
first frames that fit in that many bytes once packed for the disk loader
(tools/lzpack.py in 8 KB blocks), for a demo loaded from a floppy image.

Modes:
  lores8   160x100 in 256 colours (one palette for the clip, entries 16-255),
           double-width pixels and every line shown twice: 320x200 on screen
  bitmap2  320x200 at 2 bits a pixel (v2, X2): four shades of one tint with
           a 4x4 ordered dither

Every frame is a DMA list (32-byte descriptors, run from VRAM by one
DMA_CMD write): copies of the rectangles that changed since the frame
before, from XRAM into a decode buffer in VRAM; fills where a changed
rectangle is one colour; then one or two copies from the decode buffer into
the hidden display buffer (doubling the lines for lores8).  The CPU only
copies the list into VRAM and starts it.  A frame whose changes would cost
more than the whole picture is sent whole (one copy).

XRAM layout (8 KB pages; window 1 reads the header and the index):
  $000000  header (see HDR_* below), palette at $000100 (256 x R G B 0)
  $002000  index: per frame the list's XRAM address (3 bytes) and its
           number of descriptors (1 byte)
  ...      frames: list, then the bytes its copies read
  ...      sound for the 6581, on a page boundary: one byte per sample for
           $D418, SPF samples per frame, then a page of silence
  ...      the same for the 8580 (header +18: its page)
  ...      the same for the C64U's emulated SID (header +20: its page)
  $000040  the 6581's SID registers (25), $000060 the 8580's, $000080
           the C64U's; header +22: the C64U's SID probe sums (4 x 2 bytes,
           see tools/sound/sid_probe.s); header +20 is 0 (no C64U stream
           for the player) until they are measured

The sound is resampled to 25 x SPF samples a second and played by an NMI
every 126 cycles (PAL): SPF = 312 samples are exactly two PAL frames.
With --sid filter (the default) voices 1 and 2 go through the filter and
each sample becomes the $D418 value (of all 256: volume, filter modes,
voice 3 off) whose output is nearest, from levels measured in VICE for
each chip by tools/sound/d418_calib.py (tools/sound/d418_levels.json);
the rounding error is carried to the next sample.  --sid linear uses the
volume alone.
"""

import argparse
import json
import sys
import wave
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import lzpack  # noqa: E402

FPS = 25
SPF = 312                       # samples per video frame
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


def build(frames, sounds, mode, nframes):
    """The XRAM image for the first nframes frames (a list of decode-buffer
    arrays) and the sound: (samples for $D418, 25 SID registers) for the
    6581, the 8580 and the C64U (MODELS).  Returns (image, stats)."""
    img = bytearray(PAGE)                           # header and palette
    idx_pages = (nframes * 4 + PAGE - 1) // PAGE
    index = bytearray(idx_pages * PAGE)
    body = bytearray()
    base = INDEX + idx_pages * PAGE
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
    audio_at = []
    for sound, _ in sounds:
        audio_at.append(len(img))
        snd = np.full(nframes * SPF + PAGE, sound[-1] if len(sound) else 0, dtype=np.uint8)
        m = min(len(sound), nframes * SPF)
        snd[:m] = sound[:m]
        img += snd.tobytes()

    hdr = bytearray(64)
    hdr[0:4] = HDR_MAGIC
    hdr[4:6] = nframes.to_bytes(2, "little")
    hdr[6] = mode.lmode
    hdr[7] = mode.palbank
    hdr[8:10] = mode.stride.to_bytes(2, "little")
    hdr[10] = mode.feat2
    hdr[11] = INDEX // PAGE
    hdr[12:14] = (audio_at[0] // PAGE).to_bytes(2, "little")
    hdr[14:16] = SPF.to_bytes(2, "little")
    hdr[16] = 16                                    # first palette entry to load
    hdr[17] = 240                                   # entries
    hdr[18:20] = (audio_at[1] // PAGE).to_bytes(2, "little")    # the 8580's sound
    sums = probe_sums("c64u")
    if sums and any(sums):                          # the player knows the C64U by them
        hdr[20:22] = (audio_at[2] // PAGE).to_bytes(2, "little")
        for k, v in enumerate(sums):
            hdr[22 + 2 * k:24 + 2 * k] = v.to_bytes(2, "little")
    img[0:64] = hdr
    img[0x40:0x40 + 25] = sounds[0][1]               # SID registers, 6581
    img[0x60:0x60 + 25] = sounds[1][1]               # 8580
    img[0x80:0x80 + 25] = sounds[2][1]               # C64U
    img[PALETTE:PALETTE + 1024] = mode.palette()
    stats.update(frames=nframes, bytes=len(img), audio_at=audio_at[0], audio=len(snd) * len(sounds))
    return bytes(img), stats


def simulate(image, mode, nframes, want):
    """Run the lists as the DMA engine would (copies and fills only) and
    return the decode buffer after each frame in `want'."""
    vram = np.zeros(0x20000, dtype=np.uint8)
    out = {}
    for k in range(nframes):
        e = image[INDEX + 4 * k:INDEX + 4 * k + 4]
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


# --- sound --------------------------------------------------------------------

def read_wav(path):
    with wave.open(str(path), "rb") as w:
        ch, sw, rate, n = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        raw = w.readframes(n)
    if sw == 2:
        x = np.frombuffer(raw, dtype="<i2").astype(float) / 32768
    elif sw == 1:
        x = (np.frombuffer(raw, dtype=np.uint8).astype(float) - 128) / 128
    else:
        raise SystemExit(f"{path}: {8 * sw}-bit samples; use 8 or 16")
    return x.reshape(-1, ch).mean(axis=1), rate


def resample(x, rate, out_rate):
    """Low-pass, resample to out_rate, normalise to -1..1."""
    cut = 0.45 * out_rate / rate
    taps = np.arange(-64, 65)
    h = np.sinc(2 * cut * taps) * 2 * cut * np.hamming(len(taps))
    y = np.convolve(x, h, mode="same")
    pos = np.arange(int(len(x) * out_rate / rate)) * rate / out_rate
    y = np.interp(pos, np.arange(len(y)), y)
    return y / max(1e-9, np.max(np.abs(y)))


# SID setups (25 registers, $D400-$D418).  In each, the three voices hold a
# constant level (pulse with the test bit, gate on, sustain 15), so what
# $D418 writes moves the output.  "linear": no filter; the 16 volume steps
# (and voice 3 off) are the levels.  "filter": voices 1 and 2 go through
# the filter, cutoff at the top, so $D418's filter mode bits switch them in
# and out (the low-pass passes their level, band- and high-pass do not) and
# shift the filter's own offset: many more distinct levels than 16, which
# tools/sound/d418_calib.py measures for each chip.
def _voices(filt):
    v = [0, 0, 0, 0, 0x49, 0x00, 0xF0]
    return bytes(v * 3 + [0x00, 0xFF, filt, 0x0F])


SID_SETUPS = {"linear": _voices(0x00), "filter": _voices(0x03)}
LEVELS = Path(__file__).resolve().parent / "sound" / "d418_levels.json"


def levels_for(setup, model):
    """The measured output level of each $D418 value (256), or None."""
    if not LEVELS.exists():
        return None
    return json.loads(LEVELS.read_text()).get(setup, {}).get(model)


def quantise(y, levels):
    """Each sample (-1..1) to the $D418 value whose measured level is
    nearest, with first-order error feedback (the error is carried to the
    next sample, so it ends up as high-frequency noise).  levels: 256
    floats, or None for plain volume steps (0-15)."""
    if levels is None:
        vals = np.arange(16)
        lv = vals.astype(float)
    else:
        lv = np.asarray(levels, dtype=float)
        vals = np.arange(256)
    order = np.argsort(lv)
    lv, vals = lv[order], vals[order]
    lo, hi = lv[0], lv[-1]
    want_all = lo + (y + 1) / 2 * (hi - lo)
    out = np.empty(len(y), dtype=np.uint8)
    err = 0.0
    for i, w in enumerate(want_all):
        want = w - err
        j = int(np.searchsorted(lv, want))
        if j >= len(lv) or (j > 0 and want - lv[j - 1] < lv[j] - want):
            j -= 1
        err = lv[j] - want
        out[i] = vals[j]
    return out


MODELS = ("6581", "8580", "c64u")


def probe_sums(name):
    """The SID probe's four readback sums for a machine (sid_probe.s), or
    None when not measured."""
    if not LEVELS.exists():
        return None
    return json.loads(LEVELS.read_text()).get("probe", {}).get(name)


def sound_streams(x, rate, setup):
    """(samples, SID registers) for each of MODELS: the 6581, the 8580
    and the C64U's emulated SID."""
    y = resample(x, rate, FPS * SPF)
    out = []
    for model in MODELS:
        lv = levels_for(setup, model)
        if lv is None and setup != "linear":
            raise SystemExit(f"no measured levels for {setup} on the {model}: run tools/sound/d418_calib.py")
        out.append((quantise(y, lv), SID_SETUPS[setup]))
    return out


# --- main ---------------------------------------------------------------------

def packed_size(data):
    return sum(7 + len(lzpack.pack(data[a:a + PAGE])) for a in range(0, len(data), PAGE)) + 4


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("framedir", type=Path)
    ap.add_argument("wav", type=Path)
    ap.add_argument("-o", "--out", type=Path, required=True)
    ap.add_argument("--mode", choices=MODES, default="lores8")
    ap.add_argument("--frames", type=int, help="use only the first N frames")
    ap.add_argument("--disk-budget", type=int, help="also write OUT_disk.bin, packed to at most this")
    ap.add_argument("--preview", type=Path, help="write a PNG of decoded frames")
    ap.add_argument("--sid", choices=SID_SETUPS, default="filter",
                    help="SID setup for the sound (default: filter, measured levels)")
    ap.add_argument("--max-bytes", type=int, default=16 * 1024 * 1024 - PAGE,
                    help="XRAM the image may use (default 16 MB less a page)")
    args = ap.parse_args()

    files = sorted(args.framedir.glob("frame*.png"))
    if args.frames:
        files = files[:args.frames]
    files = files[:len(files) & ~1]                 # an even count: buffers alternate over the loop
    if not files:
        raise SystemExit(f"{args.framedir}: no frame*.png")
    nf = len(files)
    sample = [Image.open(files[i]) for i in range(0, nf, max(1, nf // 48))]
    mode = MODES[args.mode](sample)
    frames = [mode.convert(Image.open(f)) for f in files]
    x, rate = read_wav(args.wav)
    sound = sound_streams(x, rate, args.sid)

    image, stats = build(frames, sound, mode, nf)
    if len(image) > args.max_bytes:
        raise SystemExit(f"{len(image)} bytes: more than {args.max_bytes}; use --frames")

    # check: the lists rebuild every frame exactly
    sim = simulate(image, mode, nf, set(range(nf)))
    bad = [k for k in range(nf) if not np.array_equal(sim[k], frames[k])]
    if bad:
        raise SystemExit(f"decoding differs at frames {bad[:10]}")

    args.out.parent.mkdir(parents=True, exist_ok=True)
    Path(f"{args.out}.bin").write_bytes(image)
    sizes = stats.pop("sizes")
    secs = nf / FPS
    info = dict(stats, mode=mode.name, seconds=secs,
                bytes_per_frame=round(sum(sizes) / nf), max_frame=max(sizes),
                bytes_per_second=round(len(image) / secs),
                raw_frame=mode.rows * mode.cols,
                seconds_in_16mb=round((16 * 1024 * 1024 - 2 * PAGE) / (len(image) / secs), 1))

    if args.disk_budget:
        # the most frames whose image packs into the budget
        lo, hi = 2, nf
        best = None
        while lo <= hi:
            mid = (lo + hi) // 2 & ~1
            if mid < lo:
                mid = lo
            img, _ = build(frames, sound, mode, mid)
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
