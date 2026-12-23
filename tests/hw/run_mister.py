#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""Run VIC-X conformance tests on a MiSTer with the C64X core.

Each test is assembled with -D HW_RESULT (the harness then shows PASS or
FAIL xx on screen with a green or red border), copied to the MiSTer, and
started through a launch file (MGL) that loads the C64X core fresh and the
PRG into it.  After a few seconds the MiSTer takes a screenshot, which is
copied back and judged by its border colour.  A test's `; PIXEL:` lines
(from its first `; RUN:` block) that fall inside the 320x200 window are
checked on the screenshot too: the MiSTer's screenshot is 382x270 with the
window at (32,34) or (33,34) (the capture moves by a pixel from one
screenshot to the next), one line up from VICE's 384x272 one; each
screenshot is judged at whichever of the two fits better.  A test that ends
with a green border and SKIP on the top line (a feature the build lacks) is
reported as skip, with no pixels checked.  Not checked:
border pixels and the top text line, where the harness writes its result.
With the v3 core's pixel rate at 2x (hires layers, X1) the screenshot is
764x270: PIXEL x is doubled, HPIXEL x is a hires x (as in VICE's 768-wide
one), and the window starts zero to two hires pixels further right.

Needs SSH key access to the MiSTer as root.  Uses Windows' own OpenSSH
client, which takes the key; Git Bash's ssh is refused by this MiSTer.

Usage:  python run_mister.py [--host 192.168.1.73] [--rbf _Computer/C64X_20261202] [--wait 9] [test-name-substring ...]
"""

import argparse
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
TESTS = HERE.parent
REPO = TESTS.parent
sys.path.insert(0, str(TESTS))

SSH = r"C:\Windows\System32\OpenSSH\ssh.exe"
SCP = r"C:\Windows\System32\OpenSSH\scp.exe"
CC65 = Path(r"D:\Repos\TimeWarrior\tools\cc65\bin")
OUT = TESTS / "build" / "mister"
REMOTE_DIR = "/media/fat/games/C64X/vicx-tests"
MGL = "/media/fat/vicx-test.mgl"
SHOTS = "/media/fat/screenshots/C64X"
# the v3 core: a bare _Computer/C64X loads the newest date, which is v1
# (C64X_20261203) since 2026-12-03
RBF = "_Computer/C64X_20261202"

# tests that run on hardware without VICE's monitor or snapshots
DEFAULT_TESTS = ["t01_locked", "t03_unlock", "t04_id_caps", "t05_ports",
                 "t07_palette", "t08_remap", "t29_palette_split"]


def ssh(host, cmd, check=True):
    r = subprocess.run([SSH, "-o", "BatchMode=yes", f"root@{host}", cmd],
                       capture_output=True, text=True)
    if check and r.returncode != 0:
        sys.exit(f"ssh failed: {cmd}\n{r.stderr}")
    return r.stdout


def scp(src, dst):
    r = subprocess.run([SCP, "-o", "BatchMode=yes", "-q", src, dst],
                       capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"scp failed: {src} -> {dst}\n{r.stderr}")


def source(name):
    src = TESTS / f"{name}.s"
    return src if src.exists() else HERE / f"{name}.s"


def assemble(name):
    OUT.mkdir(parents=True, exist_ok=True)
    obj, prg = OUT / f"{name}.o", OUT / f"{name}.prg"
    if "vx80.bin" in source(name).read_text():
        # a check of VX80 takes its image from vx80/build
        subprocess.run([sys.executable, str(REPO / "vx80" / "build.py")], check=True)
    subprocess.run([str(CC65 / "ca65"), "-D", "HW_RESULT",
                    "-I", str(REPO / "include"), "-I", str(TESTS / "lib"),
                    "--bin-include-dir", str(REPO / "vx80" / "build"),
                    "-o", str(obj), str(source(name))], check=True)
    subprocess.run([str(CC65 / "ld65"), "-C", str(TESTS / "lib" / "test.cfg"),
                    "-o", str(prg), str(obj)], check=True)
    return prg


def png_border(path):
    """RGB of a pixel in the top-left border of a screenshot."""
    import importlib
    rt = importlib.import_module("run-tests")
    width, height, pixel = rt.png_read(path)
    return pixel(4, 4)


def pixel_checks(name, wide):
    """(x, y, rgb, negate) from the first RUN block, window pixels only;
    x in the screenshot's pixels: hires ones when `wide'."""
    checks, runs = [], 0
    for line in source(name).read_text().splitlines():
        if line.startswith("; RUN:"):
            runs += 1
        elif line.startswith(("; PIXEL:", "; HPIXEL:")) and runs == 1:
            x, y, want = line.split()[2:5]
            x, y = int(x), int(y)
            hires = line.startswith("; HPIXEL:")
            lx = x // 2 if hires else x         # in C64 pixels, for the window test
            if wide:
                x = x if hires else 2 * x
            else:
                x = lx
            neg = want.startswith("!")
            want = want.lstrip("!")
            if 32 <= lx < 352 and 43 <= y < 235:
                checks.append((x, y - 1, tuple(int(want[i:i + 2], 16) for i in (0, 2, 4)), neg))
    return checks


def check_pixels(name, path, tol=40):
    import importlib
    rt = importlib.import_module("run-tests")
    w, _, pixel = rt.png_read(path)
    wide = w > 600                      # v3 core: two pixels per C64 pixel
    border = tuple(pixel(4, 4)[:3])     # the harness's result colour
    best = None
    for dx in ((1, 2, 0) if wide else (1, 0)):
        bad = []
        for x, y, want, neg in pixel_checks(name, wide):
            got = tuple(pixel(x + dx, y)[:3])
            if got == border and not neg:
                continue    # border: the harness gives it its own colour
            close = all(abs(a - b) <= tol for a, b in zip(got, want))
            if close == neg:
                bad.append(f"({x + dx},{y}) {'%02X%02X%02X' % got} {'!' if neg else ''}{'%02X%02X%02X' % want}")
        if best is None or len(bad) < len(best):
            best = bad
    return best


# S, K, I, P in the C64's character set, a byte a row
SKIP_GLYPHS = ((0x3C, 0x66, 0x60, 0x3C, 0x06, 0x66, 0x3C, 0x00),
               (0x66, 0x6C, 0x78, 0x70, 0x78, 0x6C, 0x66, 0x00),
               (0x3C, 0x18, 0x18, 0x18, 0x18, 0x18, 0x3C, 0x00),
               (0x7C, 0x66, 0x66, 0x7C, 0x60, 0x60, 0x60, 0x00))


def shows_skip(path):
    """True when the top line starts with SKIP in white: a test of a feature
    the build lacks (harness.inc, NEED_FEAT2) ends that way, with a green
    border and nothing checked."""
    import importlib
    rt = importlib.import_module("run-tests")
    w, _, pixel = rt.png_read(path)
    wide = w > 600
    for dx in ((1, 2, 0) if wide else (1, 0)):
        x0 = (64 if wide else 32) + dx
        ok = True
        for c, glyph in enumerate(SKIP_GLYPHS):
            for row, bits in enumerate(glyph):
                for col in range(8):
                    x = x0 + (c * 8 + col) * (2 if wide else 1)
                    ink = min(pixel(x, 34 + row)[:3]) > 160
                    if ink != bool(bits & (0x80 >> col)):
                        ok = False
        if ok:
            return True
    return False


def verdict(rgb):
    r, g, b = rgb[:3]
    if g > r + 40 and g > b:
        return "pass"
    if r > g + 40 and r > b:
        return "FAIL"
    return "?"


def launch(host, prg, local, wait, rbf=RBF):
    """Copy prg to the MiSTer, start it in a freshly loaded core `rbf' by an
    MGL, and after `wait' seconds take a screenshot and copy it to `local'.
    Returns `local', or None if no screenshot appeared."""
    scp(str(prg), f"root@{host}:{REMOTE_DIR}/{prg.name}")
    mgl = (f'<mistergamedescription><rbf>{rbf}</rbf>'
           f'<file delay="2" type="f" index="1" path="vicx-tests/{prg.name}"/>'
           '</mistergamedescription>')
    ssh(host, f"printf '%s' '{mgl}' > {MGL}; "
              f"echo 'load_core {MGL}' > /dev/MiSTer_cmd")
    time.sleep(wait)
    before = set(ssh(host, f"ls {SHOTS}").split())
    ssh(host, "echo screenshot > /dev/MiSTer_cmd")
    for _ in range(20):
        time.sleep(0.5)
        new = set(ssh(host, f"ls {SHOTS}").split()) - before
        if new:
            time.sleep(0.5)
            scp(f"root@{host}:{SHOTS}/{sorted(new)[-1]}", str(local))
            return local
    return None


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--host", default="192.168.1.73")
    ap.add_argument("--wait", type=float, default=9.0,
                    help="seconds from launch to screenshot")
    ap.add_argument("--rbf", default=RBF,
                    help="the core's .rbf as an MGL names it, from /media/fat and without "
                         "the extension; a name without the date picks the newest "
                         "(default %(default)s, the v3 core)")
    ap.add_argument("names", nargs="*")
    args = ap.parse_args()

    names = DEFAULT_TESTS
    if args.names:
        # conformance tests, and the hardware checks in tests/hw
        sources = (sorted(TESTS.glob("t*.s")) + sorted(TESTS.glob("k*.s"))
                   + sorted(HERE.glob("*.s")))
        names = [n for n in (p.stem for p in sources)
                 if any(s in n for s in args.names)]

    ssh(args.host, f"mkdir -p {REMOTE_DIR} {SHOTS}")
    results = []
    for name in names:
        local = launch(args.host, assemble(name), OUT / f"{name}.png", args.wait,
                       args.rbf)
        if local is None:
            results.append((name, "no screenshot", None))
            print(f"??    {name}: no screenshot")
            continue
        v = verdict(png_border(local))
        if v == "pass" and shows_skip(local):
            v = "skip"          # the build lacks the feature: nothing checked
        bad = check_pixels(name, local) if v == "pass" else []
        if bad:
            v = "PIXEL"
        results.append((name, v, local))
        print(f"{v:5} {name}   {local}")
        for b in bad[:8]:
            print(f"        pixel {b}")

    passed = sum(1 for _, v, _ in results if v == "pass")
    skipped = sum(1 for _, v, _ in results if v == "skip")
    print(f"\n{passed}/{len(results)} passed, {skipped} skipped (see the screenshots for FAIL codes)")
    return 0 if passed + skipped == len(results) else 1


if __name__ == "__main__":
    sys.exit(main())
