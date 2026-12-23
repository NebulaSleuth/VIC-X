#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""Build the VIC-X BASIC disk image.

  python disk.py

writes build/vxbasic.d64 with VIC-X BASIC (vxbasic.prg), VX80
(../vx80/build/vx80.prg) and the example programs in examples/, tokenised
here the way the wedge's tokeniser does it, so they LOAD and LIST as if
typed.  On the disk: LOAD"VXBASIC",8 and RUN, then LOAD"VX80",8 and RUN
(either order), then LOAD and RUN an example.  80COL needs VX80.

  python disk.py --v2

writes build/vxbasic-v2.d64, the disk of the VIC-X v2.0 downloads: the same
without VX80 and 80COL, which need the text layer of VIC-X v3.

The tokeniser follows the ROM's CRUNCH with the wedge's rules on top
(vxbasic.s, ICRNCH): VIC-X's keywords are searched before the ROM's, a '$'
that does not follow a letter or a digit starts a hex constant whose
digits are copied as they are, nothing is crunched inside quotes, after
REM, or after DATA up to the next ':'.  Lower-case source letters are
PETSCII letters.
"""

import importlib.util
import os
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
BUILD = HERE / "build"
EXAMPLES = HERE / "examples"
C1541 = os.environ.get("VICX_C1541", r"D:\Repos\vice-vicx\vice\build-headless\src\c1541.exe")
DLLDIR = os.environ.get("VICX_DLLDIR", r"C:\msys64\ucrt64\bin")

ROM_KEYWORDS = (
    "END FOR NEXT DATA INPUT# INPUT DIM READ LET GOTO RUN IF RESTORE GOSUB "
    "RETURN REM STOP ON WAIT LOAD SAVE VERIFY DEF POKE PRINT# PRINT CONT LIST "
    "CLR CMD SYS OPEN CLOSE GET NEW TAB( TO FN SPC( THEN NOT STEP + - * / ^ "
    "AND OR > = < SGN INT ABS USR FRE POS SQR RND LOG EXP COS SIN TAN ATN PEEK "
    "LEN STR$ VAL ASC CHR$ LEFT$ RIGHT$ MID$ GO").split()
assert len(ROM_KEYWORDS) == 0xCC - 0x80
REM, DATA, PRINT = 0x8F, 0x83, 0x99
V3_ONLY = {"vx80", "80col"}            # need the text layer (X3), not in v2.0


def vicx_keywords():
    """The wedge's keyword table, in token order from $CC (vxbasic.s)."""
    src = (HERE / "vxbasic.s").read_text()
    table = src[src.index("kwtab:"):src.index(".byte 0", src.index("kwtab:"))]
    return re.findall(r'KW "([^"]+)"', table)


def tokenise_line(text, keywords):
    out = bytearray()
    quote = data = False
    i = 0
    while i < len(text):
        c = text[i]
        if quote or data:
            if c == '"':
                quote = not quote
            elif c == ":" and not quote:
                data = False
            out.append(petscii(c))
            i += 1
            continue
        if c == '"':
            quote = True
            out.append(petscii(c))
            i += 1
            continue
        if c == " " or "0" <= c <= ";":
            out.append(petscii(c))
            i += 1
            continue
        if c == "?":
            out.append(PRINT)
            i += 1
            continue
        if c == "$" and not (i and text[i - 1].isalnum()):
            out.append(petscii(c))
            i += 1
            while i < len(text) and text[i] in "0123456789abcdefABCDEF":
                out.append(petscii(text[i]))
                i += 1
            continue
        rest = text[i:].upper()
        for token, word in keywords:
            if rest.startswith(word):
                out.append(token)
                i += len(word)
                if token == REM:
                    out += bytes(petscii(ch) for ch in text[i:])
                    i = len(text)
                elif token == DATA:
                    data = True
                break
        else:
            out.append(petscii(c))
            i += 1
    return bytes(out)


def petscii(c):
    if "a" <= c <= "z":
        return ord(c) - 32
    if ord(c) > 0x7E:
        sys.exit(f"character {c!r} has no PETSCII here")
    return ord(c)


def tokenise(source):
    """A BASIC program (lower-case text, one numbered line each) as a PRG."""
    keywords = ([(0xCC + n, w) for n, w in enumerate(vicx_keywords())]
                + [(0x80 + n, w) for n, w in enumerate(ROM_KEYWORDS)])
    addr = 0x0801
    prg = bytearray([addr & 0xFF, addr >> 8])
    for line in source.splitlines():
        if not line.strip():
            continue
        m = re.match(r"\s*(\d+)\s?(.*)$", line)
        if not m:
            sys.exit(f"no line number: {line!r}")
        body = tokenise_line(m.group(2), keywords)
        nxt = addr + 4 + len(body) + 1
        num = int(m.group(1))
        prg += bytes([nxt & 0xFF, nxt >> 8, num & 0xFF, num >> 8]) + body + b"\0"
        addr = nxt
    prg += b"\0\0"
    return bytes(prg)


def build(outdir=BUILD, quiet=False, v2=False):
    def load(name, path):
        spec = importlib.util.spec_from_file_location(name, path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod

    basic = load("vxbuild", HERE / "build.py").build(outdir, quiet=True)
    vx80 = load("vx80build", REPO / "vx80" / "build.py").build(quiet=True)
    files = [("vxbasic", basic), ("vx80", vx80)]
    for src in sorted(EXAMPLES.glob("*.bas")):
        prg = outdir / f"{src.stem}.prg"
        prg.write_bytes(tokenise(src.read_text()))
        files.append((src.stem, prg))
    if v2:
        files = [f for f in files if f[0] not in V3_ONLY]
    d64 = outdir / ("vxbasic-v2.d64" if v2 else "vxbasic.d64")
    cmd = [C1541, "-format", "vic-x basic,vx", "d64", str(d64)]
    for name, path in files:
        cmd += ["-write", str(path), name]
    env = dict(os.environ, PATH=DLLDIR + os.pathsep + os.environ.get("PATH", ""))
    subprocess.run(cmd, check=True, env=env, capture_output=quiet)
    if not quiet:
        print(f"{d64}: " + ", ".join(name.upper() for name, _ in files))
    return d64


if __name__ == "__main__":
    build(v2="--v2" in sys.argv[1:])
