#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""dume_results - read the Dume demo's benchmark results.

  dume_results.py results.bin [--hz 50|60]      a 256-byte dump of $CF00
  dume_results.py --c64u [--hz 60]              read it from the C64U over REST
                                                (C64U_HOST, via the TRX64
                                                repo's tools/c64u.py)

The demo runs a fixed 64-frame camera path three times, at $D031 = $00,
$0F and $8F, and leaves per pass: frames drawn, VIC-X frames meanwhile, the
microseconds (CIA 1 timers) spent drawing, waiting for the lists, waiting
to show the frame and starting the next lists, and counters.
"""

import argparse
import base64
import json
import os
import struct
import sys

R_SIZE = 56
FIELDS = ["trend", "tdrain", "tflip", "tkick", "nodes", "ssecs", "segs", "drawn", "cols", "nf", "np",
          "merged", "bbox"]


def parse(b, hz):
    if b[:4] != b"DUME":
        raise SystemExit(f"no results there (starts {b[:4]!r})")
    out = []
    for k in range(b[4]):
        o = 8 + k * R_SIZE
        speed, frames = b[o], b[o + 1]
        vfr = struct.unpack_from("<H", b, o + 2)[0]
        vals = struct.unpack_from("<13I", b, o + 4)
        d = dict(zip(FIELDS, vals))
        d.update(speed=speed, frames=frames, vframes=vfr, fps=frames * hz / vfr if vfr else 0)
        out.append(d)
    return out


def show(passes):
    print(f"{'$D031':>6} {'frames':>6} {'VIC-X fr':>8} {'fps':>6} | {'per frame, ms:':<14} {'draw':>7} "
          f"{'lists':>7} {'show':>7} {'start':>7} | {'nodes':>5} {'ssecs':>5} {'segs':>5} {'drawn':>5} "
          f"{'cols':>5} {'fills':>5} {'pieces':>6}")
    for p in passes:
        n = p["frames"] or 1
        ms = lambda k: p[k] / n / 1000          # noqa: E731
        print(f"  ${p['speed']:02X} {p['frames']:>6} {p['vframes']:>8} {p['fps']:>6.2f} | {'':<14} "
              f"{ms('trend'):>7.1f} {ms('tdrain'):>7.1f} {ms('tflip'):>7.1f} {ms('tkick'):>7.1f} | "
              f"{p['nodes'] / n:>5.0f} {p['ssecs'] / n:>5.0f} {p['segs'] / n:>5.0f} {p['drawn'] / n:>5.0f} "
              f"{p['cols'] / n:>5.0f} {p['nf'] / n:>5.0f} {p['np'] / n:>6.0f}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("file", nargs="?")
    ap.add_argument("--c64u", action="store_true")
    ap.add_argument("--hz", type=int, default=50)
    args = ap.parse_args()
    if args.c64u:
        sys.path.insert(0, os.environ.get("TRX64_TOOLS", r"D:\Repos\TRX64-Ultimate-vicx\tools"))
        import c64u
        b = b""
        for off in (0, 200):
            st, d = c64u.call("GET", "/v1/machine:readmem", {"address": str(0xCF00 + off), "length": "200"})
            b += base64.b64decode(json.loads(d)["result"]["data"])
    else:
        b = open(args.file, "rb").read()
    show(parse(b, args.hz))


if __name__ == "__main__":
    main()
