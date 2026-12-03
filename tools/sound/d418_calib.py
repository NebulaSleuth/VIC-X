#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""d418_calib.py - measure the SID's output for every $D418 value.

    python d418_calib.py [--setup filter] [--model 6581|8580|both]

The video demo plays 8-bit sound through the SID's volume register by
picking, for each sample, the $D418 value whose output is nearest.  What
each value gives depends on the chip and on the SID setup (the voices held
at a constant level, the filter's routing and cutoff): with the filter in
the path, the mode bits switch filtered voices in and out and move the
filter's own offset, so the 256 values give far more than 16 levels, but
in no simple order.  This measures them.

It builds an XRAM image for demos/build/video.prg (run build.py video
first): a black clip whose sound is a square wave between each value and
$00, 16 samples each way, 1024 samples per value; plays it in headless
VICE with the given SID model, recording the sound in real time (VICE
records nothing in warp mode); and takes each value's level as the
square wave's amplitude.  A square wave rather than a held level, since
the output has a high-pass filter and a held level fades.  The levels go
into d418_levels.json next to this script (setup -> model -> 256 levels,
relative to $00), which tools/vid2vicx.py reads.

These are VICE's reSID levels.  A real chip or an FPGA SID will differ:
measure it the same way from a recording of the machine's audio output.
"""

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
sys.path.insert(0, str(REPO / "tools"))
import vid2vicx as vx  # noqa: E402

BUILD = REPO / "demos" / "build"
X64SC = os.environ.get("VICX_X64SC", r"D:\Repos\vice-vicx\vice\build-headless\src\x64sc.exe")
DLLDIR = os.environ.get("VICX_DLLDIR", r"C:\msys64\ucrt64\bin")
HALF = 16                       # samples each way
PER = 1024                      # samples per value
LEAD = 8192                     # lead-in: $0F against $00, to find the start
RATE = 44100
SAMPLE_HZ = 985248 / 126


class Black(vx.Lores8):
    def __init__(self):
        self.rgb = np.zeros((240, 3), dtype=np.uint8)
        self.rgb[1:] = 40


def stream():
    sq = np.array([1] * HALF + [0] * HALF, dtype=np.uint8)
    out = [np.tile(sq, LEAD // (2 * HALF)) * 0x0F]
    for v in range(256):
        out.append(np.tile(sq, PER // (2 * HALF)) * v)
    out.append(np.zeros(PER, dtype=np.uint8))
    return np.concatenate(out)


def record(setup, model, tmp):
    s = stream()
    nf = (len(s) + vx.SPF - 1) // vx.SPF
    nf += nf & 1
    mode = Black()
    frames = [np.full((mode.rows, mode.cols), 16, dtype=np.uint8)] * nf
    regs = vx.SID_SETUPS[setup]
    img, _ = vx.build(frames, [(s, regs)] * len(vx.MODELS), mode, nf)
    reu = bytearray((BUILD / "video.reu").read_bytes())
    sig = reu[-16:]
    reu[:] = bytes(len(reu))
    reu[:len(img)] = img
    reu[-16:] = sig                         # the player takes it as its data
    (tmp / "calib.reu").write_bytes(reu)
    wav = tmp / f"calib-{setup}-{model}.wav"
    env = dict(os.environ)
    env["PATH"] = DLLDIR + os.pathsep + env.get("PATH", "")
    secs = len(s) / SAMPLE_HZ + 4
    cmd = [X64SC, "-default", "-sound", "-sounddev", "wav", "-soundarg", wav, "-soundrate", str(RATE),
           "-sidmodel", {"6581": "0", "8580": "1"}[model],
           "-autostartprgmode", "1", "-directory", Path(X64SC).parents[2] / "data",
           "-vicx", "-reu", "-reusize", "16384", "-reuimage", tmp / "calib.reu",
           "-limitcycles", str(int(secs * 985248)), "-autostart", BUILD / "video.prg"]
    subprocess.run([str(c) for c in cmd], env=env, capture_output=True, timeout=600)
    x, rate = vx.read_wav(wav)
    return x, rate


def measure(x, rate):
    """Each value's level: the amplitude of its square wave against $00."""
    period = 2 * HALF * rate / SAMPLE_HZ
    t = np.arange(len(x))
    # find the lead-in: correlate with a square wave of the lead-in's length
    lead_n = int(LEAD * rate / SAMPLE_HZ)
    tpl = np.where((np.arange(lead_n) % period) < period / 2, 1.0, -1.0)
    xc = x - np.mean(x)
    win = xc[:int(12 * rate)]               # the clip starts in the first seconds
    n = len(win) + lead_n
    c = np.fft.irfft(np.fft.rfft(win, n) * np.conj(np.fft.rfft(tpl, n)), n)[:len(win) - lead_n]
    start = int(np.argmax(c))
    ref = c[start] / lead_n                 # level of $0F against $00, half
    need = start + int((LEAD + 256 * PER) * rate / SAMPLE_HZ)
    if need > len(x):
        raise SystemExit(f"the recording ends {(need - len(x)) / rate:.1f} s too early "
                         "(the lead-in was not found where it starts): run it again")
    levels = []
    for v in range(256):
        a = start + int((LEAD + v * PER + HALF * 4) * rate / SAMPLE_HZ)
        b = start + int((LEAD + (v + 1) * PER - HALF * 2) * rate / SAMPLE_HZ)
        seg = xc[a:b] - np.mean(xc[a:b])
        ph = (t[a:b] - start) % period
        sq = np.where(ph < period / 2, 1.0, -1.0)
        levels.append(float(np.dot(seg, sq) / len(seg) * 2))      # peak-to-peak / 1 = high - low
    return levels, float(ref * 2)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--setup", choices=vx.SID_SETUPS, default="filter")
    ap.add_argument("--model", choices=("6581", "8580", "both"), default="both")
    args = ap.parse_args()
    data = json.loads(vx.LEVELS.read_text()) if vx.LEVELS.exists() else {}
    tmp = Path(tempfile.mkdtemp(prefix="d418"))
    for model in (("6581", "8580") if args.model == "both" else (args.model,)):
        x, rate = record(args.setup, model, tmp)
        levels, ref = measure(x, rate)
        lv = np.array(levels)
        srt = np.sort(lv)
        gaps = np.diff(srt)
        span = srt[-1] - srt[0]
        print(f"{args.setup} {model}: $0F gives {ref:.4f}; levels {srt[0]:.4f} to {srt[-1]:.4f}, "
              f"largest gap {gaps.max() / span * 100:.1f}% of the range, "
              f"{int(np.sum(gaps > span / 4096))} distinct steps")
        data.setdefault(args.setup, {})[model] = [round(v, 6) for v in levels]
    vx.LEVELS.write_text(json.dumps(data, indent=0) + "\n", newline="\n")


if __name__ == "__main__":
    main()
