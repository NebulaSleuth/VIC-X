#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""Build VX80, the 80-column editor.

  python build.py

writes build/vx80.prg: LOAD"VX80",8 then RUN copies VX80 to $9000-$97FF,
lowers BASIC's top of memory to $9000, switches to 80 columns and does
NEW.  Also build/vx80.bin, VX80 as it sits in memory: a load address
($9000), then the code and data; after loading it, SYS 36870 installs and
SYS 36864 switches to 80 columns.  Needs ca65/ld65 (cc65; VICX_CC65 names
the directory).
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


def build(outdir=BUILD, quiet=False):
    outdir.mkdir(exist_ok=True)
    obj = outdir / "vx80.o"
    prg = outdir / "vx80.prg"
    labels = outdir / "vx80.lbl"
    subprocess.run([str(CC65 / "ca65"), "-I", str(REPO / "include"), "-o", str(obj),
                    str(HERE / "vx80.s")], check=True)
    subprocess.run([str(CC65 / "ld65"), "-C", str(HERE / "vx80.cfg"), "-Ln", str(labels),
                    "-o", str(prg), str(obj)], check=True)
    syms = {}
    for line in labels.read_text().splitlines():
        m = re.match(r"al ([0-9A-F]+) \.(\S+)", line)
        if m:
            syms[m.group(2)] = int(m.group(1), 16)
    code, bss = syms["__VX_SIZE__"], syms["__VXBSS_SIZE__"]
    load = syms["__VX_LOAD__"]
    data = prg.read_bytes()
    (outdir / "vx80.bin").write_bytes(bytes([0x00, 0x90])
                                      + data[2 + load - 0x0801:2 + load - 0x0801 + code])
    if not quiet:
        print(f"{prg}: $9000-${0x9000 + code + bss - 1:04X} "
              f"({code} bytes of code and data, {bss} of variables, of 2048)")
    return prg


if __name__ == "__main__":
    build()
    sys.exit(0)
