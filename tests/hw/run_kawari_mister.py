#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""Run VIC-II Kawari's own software on a MiSTer with the C64X core.

The same programs as tests/run-kawari.py runs in VICE, built the same way
(never in the Kawari repository):

- regtest, mathtest, copyfill and dma, Kawari's self-checking tests, built
  with kmain.c's KW_HW: spaces wait in the keyboard buffer for the tests
  that ask for a key, and the border ends green when the count of failures
  is the expected one (mathtest: 2, from Kawari's own 16-bit constants),
  red if not, yellow if Kawari mode could not start (any other colour: not
  finished);
- the 80-column driver (tests/kawari/k80hw.s puts it and a printed line in
  one program, since no drive holds the driver), and the ball, grogu, horse
  and split demos: their screenshots are for looking at.

Screenshots go to tests/build/mister/kawari-<name>.png.  Needs ACME and
cc65 as run-kawari.py does, and SSH key access to the MiSTer as root.

Usage:  python run_kawari_mister.py [--host 192.168.1.73] [name ...]
"""

import argparse
import importlib.util
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
TESTS = HERE.parent
sys.path.insert(0, str(HERE))
import run_mister as rm                                     # noqa: E402

spec = importlib.util.spec_from_file_location("rk", TESTS / "run-kawari.py")
rk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rk)

# seconds from launch to screenshot: the C64 start screen lasts about 9 s
WAIT = {"regtest": 25, "mathtest": 20, "copyfill": 30, "dma": 30,
        "80col": 14, "ball": 16, "grogu": 22, "horse": 22, "split": 16}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--host", default="192.168.1.73")
    ap.add_argument("--cc65", default=rk.rt.DEFAULT_CC65)
    ap.add_argument("--rbf", default=rm.RBF,
                    help=f"core to load, from /media/fat (default {rm.RBF})")
    ap.add_argument("names", nargs="*")
    args = ap.parse_args()
    names = args.names or list(rk.SELF) + list(rk.VISUAL)

    rm.OUT.mkdir(parents=True, exist_ok=True)
    rm.ssh(args.host, f"mkdir -p {rm.REMOTE_DIR} {rm.SHOTS}")
    judged = passed = 0
    for name in names:
        if name in rk.SELF:
            prg = rk.build_self(name, args.cc65, hw=True)
        elif name == "80col":
            prg = rk.build_80col_hw(args.cc65)
        elif name in rk.VISUAL:
            prg = rk.build_visual(name)
        else:
            sys.exit(f"unknown name {name}")
        # one name per program on the MiSTer, apart from the conformance tests
        remote = prg.with_name(f"kawari-{name}.prg")
        remote.write_bytes(prg.read_bytes())
        local = rm.launch(args.host, remote, rm.OUT / f"kawari-{name}.png",
                          WAIT.get(name, 20), args.rbf)
        if local is None:
            print(f"??    {name}: no screenshot")
            if name in rk.SELF:
                judged += 1
            continue
        if name in rk.SELF:
            judged += 1
            v = rm.verdict(rm.png_border(local))     # "?": not finished
            passed += v == "pass"
            print(f"{v:5} {name}   {local}")
        else:
            print(f"shot  {name}   {local}")
    if judged:
        print(f"\n{passed}/{judged} self-checking programs passed")
    return 0 if passed == judged else 1


if __name__ == "__main__":
    sys.exit(main())
