#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""d418_board.py - measure a machine's SID for the video demo's sound, from
a recording of its audio output.

d418_calib.py measures VICE.  A real or FPGA SID gives other levels for
the 256 $D418 values (the C64U's emulated SID differs from VICE's 6581 by
up to 18% of the range), and sound mapped to the wrong levels is noisy.
This measures a machine that streams its audio (the Ultimate's UDP audio
stream; the VIC-X core has none, so run the machine's plain C64 core):

  python d418_board.py player [--model c64u]
      builds build/d418play.prg (needs no VIC-X; from d418_player.s): the
      calibration (a square wave between each value and $00), then 2.6 s
      of the clip mapped to --model's levels (A), a gap, the same with the
      volume alone (B), and again.  Run it on the machine with its audio
      stream going to this computer.
  python d418_board.py record OUT.wav [--seconds 100] [--port 11001]
      records the stream (audio packets: 2-byte sequence number, 192
      stereo 16-bit frames at 48 kHz; other packets are ignored).  Do not
      open the machine's menu while it records: that pauses the C64 but
      not the stream.
  python d418_board.py levels REC.wav --model c64u
      finds the calibration and stores the 256 levels in
      d418_levels.json under filter -> MODEL.
  python d418_board.py snr REC.wav [--model c64u]
      the signal-to-noise ratio of A and B against the clip (40 Hz to
      3.5 kHz).

The player then has to recognise the machine: sid_probe.s measures its
SID readback sums, which go into d418_levels.json under probe -> MODEL.
"""

import argparse
import json
import os
import socket
import struct
import subprocess
import sys
import time
import wave
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
sys.path.insert(0, str(REPO / "tools"))
import vid2vicx as vx  # noqa: E402

BUILD = HERE / "build"
CC65 = Path(os.environ.get("VICX_CC65", r"D:\Repos\TimeWarrior\tools\cc65\bin"))
CLIP = REPO / "demos" / "build" / "video_frames" / "sound.wav"
HALF, PER, LEAD = 16, 1024, 8192             # as d418_player.s plays them
EXCERPT = 0xD000 - 0x2000                     # the player's room for it
PART = 20480                                  # samples of A and of B
GAP = EXCERPT - 2 * PART
LOOP = LEAD + 256 * PER + PER + EXCERPT + 8192
SAMPLE_HZ = 985248 / 126                      # PAL


def clip_excerpt():
    x, rate = vx.read_wav(CLIP)
    return vx.resample(x, rate, vx.FPS * vx.SPF)[:PART]


def cmd_player(args):
    BUILD.mkdir(exist_ok=True)
    ideal = clip_excerpt()
    lv = vx.levels_for("filter", args.model)
    if lv is None:
        raise SystemExit(f"no levels for {args.model} in {vx.LEVELS.name}: measure them first")
    a = vx.quantise(ideal, lv)
    b = vx.quantise(ideal, None)
    (BUILD / "excerpt.bin").write_bytes(bytes(a) + bytes(GAP) + bytes(b))
    (BUILD / "sid_regs.inc").write_text(
        "sid_regs: .byte " + ", ".join(f"${r:02X}" for r in vx.SID_SETUPS["filter"]) +
        f"\nEXCERPT_LEN = {EXCERPT}\n", newline="\n")
    obj, prg = BUILD / "d418play.o", BUILD / "d418play.prg"
    subprocess.run([CC65 / "ca65", "-I", BUILD, "--bin-include-dir", BUILD, "-o", obj, HERE / "d418_player.s"],
                   check=True)
    subprocess.run([CC65 / "ld65", "-C", HERE / "d418_player.cfg", "-o", prg, obj], check=True)
    print(f"{prg}: calibration, then A ({args.model} levels) and B (volume alone)")


def cmd_record(args):
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    u.bind(("0.0.0.0", args.port))
    u.settimeout(1800)
    print(f"waiting for the audio stream on UDP port {args.port}", flush=True)
    while True:
        d = u.recvfrom(2048)[0]
        if len(d) == 770:
            break
    pk = [d]
    u.settimeout(5)
    t0 = time.time()
    try:
        while time.time() - t0 < args.seconds:
            d = u.recvfrom(2048)[0]
            if len(d) == 770:
                pk.append(d)
    except socket.timeout:
        print("the stream stopped early")
    seq = [struct.unpack("<H", p[:2])[0] for p in pk]
    lost = sum(1 for a, b in zip(seq, seq[1:]) if (b - a) & 0xFFFF != 1)
    a = np.frombuffer(b"".join(p[2:] for p in pk), "<i2").reshape(-1, 2).astype(float)
    with wave.open(str(args.out), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(48000)
        w.writeframes(a.mean(axis=1).astype("<i2").tobytes())
    print(f"{args.out}: {len(pk)} packets, {lost} gaps")


class Recording:
    """A recording of d418play.prg, aligned on its calibration."""

    def __init__(self, path):
        x, self.rate = vx.read_wav(path)
        self.x = x - np.mean(x)
        rate, hz = self.rate, SAMPLE_HZ
        self.spb = rate * PER / hz                   # recorded samples per value
        win, hop = int(self.spb / 2), max(1, int(self.spb / 64))
        f0 = hz / (2 * HALF)
        env = np.array([abs(self.lockin(i, i + win, 0, f0)) for i in range(0, len(self.x) - win, hop)])
        cs = np.concatenate([[0], np.cumsum(env)])

        def mean(a, b):
            return (cs[b] - cs[a]) / max(1, b - a)
        bl = self.spb / hop
        last = len(env) - int((LEAD / PER + 256 + 1) * bl)
        if last < 1:
            raise SystemExit(f"{path}: too short for a whole calibration")
        # the lead-in: 8 equal blocks of $0F, after silence and before
        # value $00 (silent).  Several rows of values look alike, so a
        # looser test can lock on to the wrong place.
        best = None
        for i in range(last):
            lead = np.array([mean(i + int(k * bl + bl * 0.2), i + int((k + 1) * bl - bl * 0.2)) for k in range(8)])
            pre = mean(max(0, i - int(6 * bl)), max(1, i - int(0.3 * bl)))
            post = mean(i + int(8.2 * bl), i + int(8.8 * bl))
            score = lead.mean() - 4 * lead.std() - 2 * post - 2 * pre
            if best is None or score > best[0]:
                best = (score, i * hop)
        self.hz = hz
        self.start = self.align(best[1])
        nxt = self.start + int(LOOP * rate / hz)
        if nxt + int(LEAD * rate / hz) + self.spb < len(self.x):  # the next loop: the clock ratio
            nxt = self.align(nxt)
            self.hz = hz * LOOP * rate / hz / (nxt - self.start)
        print(f"calibration at {self.start / rate:.2f} s, sample clock x{self.hz / SAMPLE_HZ:.6f}")

    def lockin(self, a, b, t0, f):
        t = (np.arange(b - a) + t0) / self.rate
        s = self.x[a:b]
        return complex(np.dot(s, np.cos(2 * np.pi * f * t)), -np.dot(s, np.sin(2 * np.pi * f * t))) * 2 / len(s)

    def align(self, st):
        """The lead-in exactly: silence on both sides, so its fundamental peaks."""
        n = int(LEAD * self.rate / self.hz)
        cands = [int(st + d) for d in np.arange(-self.spb, self.spb, self.spb / 256)
                 if st + d >= 0 and st + d + n <= len(self.x)]
        return max(cands, key=lambda q: abs(self.lockin(q, q + n, 0, self.hz / (2 * HALF))))

    def at(self, sample):
        """Recording position of the player's sample number `sample'."""
        return self.start + sample * self.rate / self.hz

    def levels(self):
        f = self.hz / (2 * HALF)
        ref = np.angle(self.lockin(self.start, int(self.at(LEAD)), 0, f))
        out = []
        for v in range(256):
            a, b = int(self.at(LEAD + v * PER + 64)), int(self.at(LEAD + (v + 1) * PER - 32))
            c = self.lockin(a, b, a - self.start, f)
            out.append(abs(c) * np.cos(np.angle(c) - ref) * np.pi / 4)    # fundamental -> step
        lv = np.array(out)
        return lv / lv[0x0F]


def cmd_levels(args):
    lv = Recording(args.wav).levels()
    srt = np.sort(lv)
    gaps = np.diff(srt)
    print(f"levels {srt[0]:.3f} to {srt[-1]:.3f} (x $0F), largest gap {gaps.max() / (srt[-1] - srt[0]) * 100:.1f}% "
          f"of the range; volume alone:", np.round(lv[:16], 3))
    data = json.loads(vx.LEVELS.read_text())
    data.setdefault("filter", {})[args.model] = [round(float(v), 6) for v in lv]
    vx.LEVELS.write_text(json.dumps(data, indent=0) + "\n", newline="\n")
    print(f"stored as filter -> {args.model} in {vx.LEVELS}")


def band(s, rate, lo=40, hi=3500):
    f = np.fft.rfftfreq(len(s), 1 / rate)
    S = np.fft.rfft(s)
    S[(f < lo) | (f > hi)] = 0
    return np.fft.irfft(S, len(s))


def cmd_snr(args):
    rec = Recording(args.wav)
    ideal = clip_excerpt()
    ex0 = LEAD + 256 * PER + PER
    for name, off in (("A", 0), ("B", PART + GAP)):
        a = int(rec.at(ex0 + off))
        n = int(PART * rec.rate / rec.hz)
        seg = rec.x[a - 2000:a + n + 2000]
        t = (np.arange(len(seg)) - 2000) * rec.hz / rec.rate
        k = np.floor(t).astype(int)
        ref = np.where((k >= 0) & (k < PART), ideal[np.clip(k, 0, PART - 1)], 0.0)   # held, as the SID gets it
        rb, ib = band(seg, rec.rate), band(ref, rec.rate)
        best = None
        for d in range(-400, 401, 2):
            r = np.roll(ib, d)
            g = np.dot(rb, r) / np.dot(r, r)
            e = rb[2500:-2500] - g * r[2500:-2500]
            if best is None or np.dot(e, e) < best[0]:
                best = (np.dot(e, e), g * r[2500:-2500])
        what = f"{args.model} levels" if name == "A" else "volume alone"
        print(f"{name} ({what}): "
              f"SNR {10 * np.log10(np.dot(best[1], best[1]) / best[0]):.1f} dB")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("player")
    p.add_argument("--model", default="c64u")
    p = sub.add_parser("record")
    p.add_argument("out", type=Path)
    p.add_argument("--seconds", type=float, default=100)
    p.add_argument("--port", type=int, default=11001)
    p = sub.add_parser("levels")
    p.add_argument("wav", type=Path)
    p.add_argument("--model", required=True)
    p = sub.add_parser("snr")
    p.add_argument("wav", type=Path)
    p.add_argument("--model", default="c64u")
    args = ap.parse_args()
    {"player": cmd_player, "record": cmd_record, "levels": cmd_levels, "snr": cmd_snr}[args.cmd](args)


if __name__ == "__main__":
    main()
