#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""Run the VIC-X BASIC tests headless in the VICE fork.

Each tests/basic/bNN_*.bas file is a BASIC program, typed into x64sc with
-keybuf after VIC-X BASIC (basic/build/vxbasic.prg) has been autostarted and
installed.  The runner then types RUN.  The program ends with
POKE 55295,<code> (VICE's debug cartridge at $D7FF): VICE exits with that
value, 0 = pass, otherwise the number of the failing check.  A BASIC error
stops the program at READY, so the run ends at the cycle limit; the exit
screenshot (tests/build/<name>-<n>.png) shows the message.

Write the programs in lower case: -keybuf types upper case as shifted
characters.  Directives are lines starting with #:

    # RUN: <x64sc options>          one run (default -vicx); repeat for more.
                                    {basic} is basic/build.  A run with
                                    -vicxbasic installs through VICE's host
                                    install, without autostarting the PRG
    # PIXEL: <x> <y> <RRGGBB>       as in run-tests.py, for the preceding RUN
    # HPIXEL: <x> <y> <RRGGBB>
    # EXIT: cycle-limit             the run is expected to end at the cycle
                                    limit
    # FILE: <name> <n>              before the runs, writes tests/build/<name>
                                    (drive 8 is that directory): a load
                                    address $1000, then n bytes of i mod 251
    # THEN: <line>                  typed after RUN, so it runs at READY once
                                    the program stops (with an error, say);
                                    "goto 500" keeps the variables
    # PRG: vx80                     autostart VX80 (vx80/build/vx80.prg)
                                    instead of VIC-X BASIC's PRG, so the
                                    program is typed into VX80's 80-column
                                    editor; with -vicxbasic VIC-X BASIC is
                                    there too

Usage:  python run-basic.py [options] [test-name-substring ...]
"""

import argparse
import importlib.util
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent

spec = importlib.util.spec_from_file_location("run_tests", HERE / "run-tests.py")
rt = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rt)
sys.path.insert(0, str(REPO / "basic"))
import build as vxbuild  # noqa: E402

spec = importlib.util.spec_from_file_location("vx80build", REPO / "vx80" / "build.py")
vx80build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vx80build)


def parse(path):
    """Directives (as run-tests.parse_test, with # comments) and the program."""
    lines, header, after, files, prg = [], [], [], [], None
    for line in path.read_text(encoding="utf-8").splitlines():
        m = re.match(r"#\s*THEN:\s*(.*?)\s*$", line)
        f = re.match(r"#\s*FILE:\s*(\S+)\s+(\d+)\s*$", line)
        g = re.match(r"#\s*PRG:\s*(\S+)\s*$", line)
        if g:
            prg = g.group(1)
        elif m:
            after.append(m.group(1))
        elif f:
            files.append((f.group(1), int(f.group(2))))
        elif line.startswith("#"):
            header.append(";" + line[1:])
        elif line.strip():
            if len(line.rstrip()) > 79:     # the screen editor takes 80
                raise SystemExit(f"{path.name}: line longer than 79 characters: {line}")
            lines.append(line.rstrip())
    tmp = rt.HERE / "build" / (path.stem + ".hdr")
    tmp.write_text("\n".join(header) + "\n", encoding="utf-8")
    runs, _ = rt.parse_test(tmp)
    tmp.unlink()
    return runs, lines, after, files, prg


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("filters", nargs="*", help="only run tests whose name contains one of these")
    ap.add_argument("--x64sc", default=rt.DEFAULT_X64SC)
    ap.add_argument("--dlldir", default=rt.DEFAULT_DLLDIR)
    ap.add_argument("--cycles", default="60000000", help="cycle limit per run")
    ap.add_argument("-v", "--verbose", action="store_true", help="show VICE output")
    opts = ap.parse_args()

    x64sc = Path(opts.x64sc)
    data = x64sc.parents[2] / "data"
    outdir = HERE / "build"
    outdir.mkdir(exist_ok=True)
    env = dict(rt.os.environ)
    env["PATH"] = opts.dlldir + rt.os.pathsep + env.get("PATH", "")
    prg = vxbuild.build(quiet=True)
    prgs = {"vx80": vx80build.build(quiet=True)}

    tests = sorted((HERE / "basic").glob("b[0-9][0-9]_*.bas"))
    if opts.filters:
        tests = [t for t in tests if any(f in t.stem for f in opts.filters)]

    total = failed = 0
    for src in tests:
        runs, lines, after, files, which = parse(src)
        for name, n in files:
            (outdir / name).write_bytes(bytes([0x00, 0x10]) + bytes(i % 251 for i in range(n)))
        keys = "\\n".join(lines + ["run"] + after) + "\\n"
        for n, run in enumerate(runs, 1):
            total += 1
            label = f"{src.stem} [{' '.join(run['args'])}]"
            shot = outdir / f"{src.stem}-{n}.png"
            if shot.exists():
                shot.unlink()
            cmd = ([str(x64sc)] + rt.BASE_ARGS
                   + ["-limitcycles", opts.cycles, "-directory", str(data),
                      "-exitscreenshot", str(shot),
                      "-busdevice8", "-fs8", str(outdir)]
                   # VIC-X BASIC's presets and VX80 use v3 features
                   + (["-vicxfeat2", "255"] if "-vicx" in run["args"] else [])
                   + [a.replace("{basic}", str(prg.parent)) for a in run["args"]]
                   + ["-keybuf", keys])
            if which:
                cmd += ["-autostart", str(prgs[which])]
            elif "-vicxbasic" not in run["args"]:
                cmd += ["-autostart", str(prg)]
            try:
                p = subprocess.run(cmd, env=env, capture_output=True, text=True,
                                   errors="replace", timeout=180, cwd=outdir)
                code, out = p.returncode, p.stdout + p.stderr
            except subprocess.TimeoutExpired:
                code, out = None, "timeout"
            problems = []
            if run["cyclelimit"]:
                if "cycle limit reached" not in out:
                    problems.append(f"expected to run into the cycle limit, exit {code}")
            elif code != 0:
                if code is None:
                    problems.append("timed out")
                elif "cycle limit reached" in out:
                    problems.append(f"cycle limit reached (no result; see {shot.name})")
                else:
                    problems.append(f"check {code} failed")
            for (x, y, rgb, neg, hires) in run["pixels"]:
                if not shot.exists():
                    problems.append("no screenshot")
                    break
                w, _, pixel = rt.png_read(shot)
                got = pixel(x if hires else x * (2 if w > 600 else 1), y)
                if (got != rgb) if neg else (got == rgb):
                    continue
                want = ("not " if neg else "") + "%02X%02X%02X" % rgb
                problems.append(f"pixel {x},{y} is %02X%02X%02X, want {want}" % got)
            failed += bool(problems)
            print(("FAIL  " if problems else "pass  ") + label
                  + (": " + "; ".join(problems) if problems else ""))
            if opts.verbose:
                print(out)
    print(f"\n{total - failed}/{total} runs passed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
