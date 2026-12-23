# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
"""Run VIC-II Kawari's own software on VIC-X's Kawari front-end in VICE.

Kawari's software is built from the vicii-kawari repository's disks/
folder (default ../vicii-kawari next to this repository, or VICX_KAWARI),
never in that repository: objects and programs go to tests/build/kawari/.
See notes/v3-plan.md section 8.8.

Self-checking tests (cc65): regtest, mathtest, copyfill and dma, run by
tests/kawari/kmain.c in place of Kawari's menu; a run passes when no test
prints FAIL (the count comes back through the debug cartridge).  The IRQ
tests wait for a key once they have drawn, so those runs type spaces.

Visual runs (ACME; VICX_ACME or acme on PATH): the 80-column driver and
the ball, grogu, horse and split demos.  Each leaves a screenshot in
tests/build/kawari/ and passes if VICE reaches the cycle limit and the
screenshot's checks hold.

    python tests/run-kawari.py [name ...]
"""

import argparse
import importlib.util
import os
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
OUT = HERE / "build" / "kawari"

spec = importlib.util.spec_from_file_location("rt", HERE / "run-tests.py")
rt = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rt)

KAWARI = Path(os.environ.get("VICX_KAWARI", REPO.parent / "vicii-kawari")) / "disks"
ACME = os.environ.get("VICX_ACME") or shutil.which("acme") \
    or str(REPO.parent / "tools-acme" / "acme0.97win" / "acme" / "acme.exe")

COMMON = ["data", "util", "flash", "init", "hires"]

# self-checking programs: test directory, the T() calls, keys to type, and
# the failures expected.  mathtest: umult_1 and smult_1 compare with
# 65535u*65535u and -32767*32767, which cc65 works out in 16-bit int (1 and
# -1), so they fail on any chip; k03 checks the multiply instead.
SELF = {
    "regtest": ("regtest", [
        "auto_inc_vmem_a_16()", "auto_inc_vmem_a_wrap()",
        "auto_inc_vmem_b_16()", "auto_inc_vmem_b_wrap()",
        "auto_dec_vmem_a_16()", "auto_dec_vmem_a_wrap()",
        "auto_dec_vmem_b_16()", "auto_dec_vmem_b_wrap()",
        "noop_vmem_a()", "noop_vmem_b()", "vmem_a()", "vmem_b()",
        "vmem_idx_a()", "vmem_idx_b()"], None, 0),
    "mathtest": ("mathtest", ["umult_1()", "smult_1()", "udiv_1()", "sdiv_1()"], None, 2),
    "copyfill": ("copyfill", [
        "vmem_copy(1)", "vmem_copy(2)", "vmem_copy_overlap()", "vmem_fill()",
        "test_copy_irq()", "test_fill_irq()", "test_copy_overlay()"], "  ", 0),
    "dma": ("dma", ["dma()", "dma_irq()"], " ", 0),
}

# visual programs: source, build directory under disks/, a BASIC loader or
# None (autostart the program itself), keys, cycles, pixel checks
# (x, y in C64 pixels as in run-tests.py, colour, or "!colour")
VISUAL = {
    "80col": ("util/80col/80col-51200.asm",
              '10 ifa=0thena=1:load"80col-51200",8,1\n20 sys51200\n',
              'print"hello kawari"\\n', "60000000",
              [(160, 180, "2C3DEC"), (33, 94, "!2C3DEC"), (34, 92, "2C3DEC")]),
    "ball": ("demo/ball/ball.asm", None, None, "30000000",
             [(160, 130, "!000000"), (20, 20, "000000")]),   # it cycles colours
    "grogu": ("demo/hires/grogu.asm", None, None, "8000000",
              [(160, 60, "616551"), (200, 150, "71715D"), (10, 10, "69824D")]),
    "horse": ("demo/hires/horse.asm", None, None, "8000000",
              [(300, 30, "005900"), (40, 200, "555955")]),
    "split": ("demo/split/split.asm", None, None, "60000000",
              [(160, 150, "B7631E"), (160, 80, "2C3DEC")]),
}


def cl65(cc65, *args):
    subprocess.run([str(Path(cc65) / "cl65")] + [str(a) for a in args], check=True)


def build_self(name, cc65, hw=False):
    """Build one self-checking program; with hw, for hardware (kmain.c's
    KW_HW: keys from the keyboard buffer, the result in the border)."""
    tdir, calls, _, expect = SELF[name]
    util = KAWARI / "util"
    src = util / "tests" / tdir
    out = OUT / "hw" / name if hw else OUT / name
    out.mkdir(parents=True, exist_ok=True)
    (out / "kt_list.h").write_text("".join(f"    T({c});\n" for c in calls))
    inc = ["--include-dir", util / "include", "--include-dir", src, "--include-dir", out]
    objs = []
    for c in COMMON:
        o = out / f"common_{c}.o"
        cl65(cc65, *inc, "-o", o, "-c", util / "common" / f"{c}.c")
        objs.append(o)
    for f in sorted(src.glob("test*.c")):
        if f.name == "test_time.c":
            continue                            # not linked by Kawari either
        o = out / (f.stem + ".o")
        cl65(cc65, *inc, "-o", o, "-c", f)
        objs.append(o)
    o = out / "kmain.o"
    hwdef = ["-D", "KW_HW", "-D", f"KW_EXPECT={expect}"] if hw else []
    cl65(cc65, *inc, *hwdef, "-o", o, "-c", HERE / "kawari" / "kmain.c")
    objs.append(o)
    prg = out / f"{name}.prg"
    cl65(cc65, "-o", prg, *objs)
    return prg


def build_visual(name):
    asm, loader, _, _, _ = VISUAL[name]
    src = KAWARI / asm
    OUT.mkdir(parents=True, exist_ok=True)
    stem = src.stem
    prg = OUT / f"{stem}.prg"
    subprocess.run([ACME, "-I", str(KAWARI / "demo" / "include"), "--cpu", "6510",
                    "-f", "cbm", "-o", str(prg), src.name], check=True, cwd=src.parent)
    if loader is None:
        return prg
    shutil.copyfile(prg, OUT / stem)            # drive 8 finds it by name
    bas = OUT / f"{name}-loader.bas"
    bas.write_text(loader)
    lprg = OUT / f"{name}-loader.prg"
    petcat = os.environ.get("VICX_PETCAT") or shutil.which("petcat") or "petcat"
    subprocess.run([petcat, "-w2", "-o", str(lprg), "--", str(bas)], check=True)
    return lprg


def build_80col_hw(cc65):
    """The 80-column driver and a line printed through it, in one program
    (tests/kawari/k80hw.s), for hardware with no drive holding the driver."""
    build_visual("80col")
    out = OUT / "hw"
    out.mkdir(parents=True, exist_ok=True)
    prg = out / "80col.prg"
    cl65(cc65, "-t", "c64", "-C", "c64-asm.cfg", "-u", "__EXEHDR__",
         "--bin-include-dir", OUT, "-o", prg, HERE / "kawari" / "k80hw.s")
    return prg


def run(prg, x64sc, data, env, cycles, keys, shot):
    cmd = [str(x64sc)] + rt.BASE_ARGS + ["-vicx", "-vicxfeat2", "255", "-vicxkawari", "-limitcycles", cycles,
                                         "-directory", str(data),
                                         "-busdevice8", "-fs8", str(OUT),
                                         "-exitscreenshot", str(shot)]
    if keys:
        cmd += ["-keybuf", keys]
    cmd += ["-autostart", str(prg)]
    try:
        p = subprocess.run(cmd, env=env, capture_output=True, text=True,
                           errors="replace", timeout=300, cwd=OUT)
        return p.returncode, p.stdout + p.stderr
    except subprocess.TimeoutExpired:
        return None, "timeout"


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("names", nargs="*")
    ap.add_argument("--x64sc", default=rt.DEFAULT_X64SC)
    ap.add_argument("--cc65", default=rt.DEFAULT_CC65)
    ap.add_argument("-v", "--verbose", action="store_true")
    opts = ap.parse_args()
    if not KAWARI.is_dir():
        sys.exit(f"no Kawari repository at {KAWARI.parent} (set VICX_KAWARI)")
    x64sc = Path(opts.x64sc)
    data = x64sc.parents[2] / "data"
    env = dict(os.environ)
    env["PATH"] = rt.DEFAULT_DLLDIR + os.pathsep + env.get("PATH", "")
    names = opts.names or list(SELF) + list(VISUAL)
    total = failed = 0
    for name in names:
        total += 1
        shot = OUT / f"{name}.png"
        if shot.exists():
            shot.unlink()
        if name in SELF:
            prg = build_self(name, opts.cc65)
            code, out = run(prg, x64sc, data, env, "60000000", SELF[name][2], shot)
            if code == SELF[name][3]:
                problem = None
            elif code is None:
                problem = "timed out"
            elif "cycle limit reached" in out:
                problem = "cycle limit reached (no result written)"
            else:
                problem = f"{code} failed" if code < 97 else f"could not start ({code})"
        elif name in VISUAL:
            prg = build_visual(name)
            _, _, keys, cycles, pixels = VISUAL[name]
            code, out = run(prg, x64sc, data, env, cycles, keys, shot)
            problem = None if "cycle limit reached" in out else f"exit {code}"
            if problem is None and pixels:
                w, _, pixel = rt.png_read(shot)
                for (x, y, col) in pixels:
                    neg = col.startswith("!")
                    rgb = tuple(int(col.lstrip("!")[i:i + 2], 16) for i in (0, 2, 4))
                    got = pixel(x * (2 if w > 600 else 1), y)
                    if (got == rgb) == neg:
                        problem = f"pixel {x},{y} is %02X%02X%02X" % got
                        break
        else:
            sys.exit(f"unknown name {name}")
        if problem:
            failed += 1
            print(f"FAIL  {name}: {problem}  ({shot.name})")
        else:
            print(f"pass  {name}  ({shot.name})")
        if opts.verbose or problem:
            print("\n".join(l for l in out.splitlines() if "VIC-X" in l or "rror" in l)[-2000:])
    print(f"\n{total - failed}/{total} runs passed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
