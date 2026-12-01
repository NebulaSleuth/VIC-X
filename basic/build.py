#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""Build VIC-X BASIC.

  python build.py

writes build/vxbasic.prg (LOAD"VXBASIC",8 then RUN: installs the wedge,
lowers BASIC's top of memory to $9800 and does NEW) and build/vxbasic.bin,
the image a host installs: a load address ($9800), then the 14,080 bytes
$9800-$CEFF.  The back end is at $9800, $A000-$BFFF (RAM under the BASIC
ROM) is zeros, and the front end is at $C000; its first 12 bytes are the
values for $0300-$030B.  A host writes the image at its load address after
BASIC's cold start and copies those 12 bytes to $0300.  The wedge lowers
BASIC's top of memory itself, at the next typed line.
"""

import os
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
BUILD = HERE / "build"
CC65 = Path(os.environ.get("VICX_CC65", r"D:\Repos\TimeWarrior\tools\cc65\bin"))
PARTS = (("WEDGE", 0xC000, 0x0F00), ("WEDGELO", 0x9800, 0x0800))
IMAGE = 0x9800                  # host image: $9800-$CEFF
IMAGE_END = 0xCF00


def build(outdir=BUILD, quiet=False):
    outdir.mkdir(exist_ok=True)
    obj = outdir / "vxbasic.o"
    prg = outdir / "vxbasic.prg"
    labels = outdir / "vxbasic.lbl"
    subprocess.run([str(CC65 / "ca65"), "-I", str(REPO / "include"), "-o", str(obj),
                    str(HERE / "vxbasic.s")], check=True)
    subprocess.run([str(CC65 / "ld65"), "-C", str(HERE / "vxbasic.cfg"), "-Ln", str(labels),
                    "-o", str(prg), str(obj)], check=True)
    syms = {}
    for line in labels.read_text().splitlines():
        m = re.match(r"al ([0-9A-F]+) \.(\S+)", line)
        if m:
            syms[m.group(2)] = int(m.group(1), 16)
    data = prg.read_bytes()
    report = []
    image = bytearray(IMAGE_END - IMAGE)
    for seg, run, room in PARTS:
        load, size = syms[f"__{seg}_LOAD__"], syms[f"__{seg}_SIZE__"]
        if syms[f"__{seg}_RUN__"] != run:
            sys.exit(f"{seg} runs at ${syms[f'__{seg}_RUN__']:04X}, not ${run:04X}")
        body = data[2 + load - 0x0801:2 + load - 0x0801 + size]
        if len(body) != size or size > room:
            sys.exit(f"{seg} is {size} bytes (at most {room})")
        image[run - IMAGE:run - IMAGE + size] = body
        report.append(f"${run:04X}-${run + size - 1:04X} ({size} of {room})")
    (outdir / "vxbasic.bin").write_bytes(bytes([IMAGE & 0xFF, IMAGE >> 8]) + image)
    if not quiet:
        print(f"vxbasic.prg {len(data)} bytes, wedge " + ", ".join(report))
    return prg


if __name__ == "__main__":
    build()
