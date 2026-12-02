#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""gen_video.py - render the footage for the `video' demo: frames and sound.

A small numpy raytracer draws nine glossy balls bouncing in a row on a
reflective checkerboard at sunset, filmed from six camera shots.  Ball i
bounces 24 + i times in the 48-second clip (its period and height follow
from one gravity), so the row starts in step, drifts through waves and
patterns, and lands in step again as the clip loops.  Every bounce plays a
marimba note, a pentatonic step per ball, over a quiet drone: the sound is
made from the same bounce times as the pictures, so any drift between
picture and sound would show.

  python gen_video.py OUTDIR [--seconds 48] [--jobs N]

writes OUTDIR/frame0000.png ... (320x200, 25 per second) and
OUTDIR/sound.wav (44.1 kHz, 16-bit mono).  Everything is computed here: the
footage is original and free to ship.  Needs numpy and Pillow.
"""

import argparse
import math
import os
import wave
from multiprocessing import Pool
from pathlib import Path

import numpy as np
from PIL import Image

W, H = 320, 200
FPS = 25
LENGTH = 48.0                       # seconds; every ball lands on the loop point
NB = 9
RAD = 0.42
GRAV = 5.0
BOUNCES = [24 + i for i in range(NB)]               # bounces in LENGTH seconds
PERIOD = [LENGTH / n for n in BOUNCES]
HEIGHT = [GRAV * p * p / 8 for p in PERIOD]          # apex above the floor contact
XS = [(i - (NB - 1) / 2) * 1.05 for i in range(NB)]
SUN = np.array([-0.62, 0.48, 0.42])
SUN /= np.linalg.norm(SUN)
EPS = 1e-3

# (start second, camera position, look-at point, vertical field of view)
SHOTS = [
    (0, (0.0, 2.0, 9.5), (0.0, 1.2, 0.0), 46),
    (8, (7.6, 0.55, 4.6), (-1.0, 1.0, 0.0), 44),
    (16, (0.0, 8.5, 6.5), (0.0, 0.6, 0.0), 48),
    (24, (1.6, 0.8, 3.9), (-0.6, 1.1, 0.0), 54),
    (32, (-7.6, 0.55, 4.6), (1.0, 1.0, 0.0), 44),
    (40, (0.0, 2.0, 9.5), (0.0, 1.2, 0.0), 46),
]


def hue(h):
    r, g, b = (max(0.0, min(1.0, 2 - abs(6 * ((h + o) % 1) - 3))) for o in (0, 2 / 3, 1 / 3))
    return np.array([0.15 + 0.8 * r, 0.15 + 0.8 * g, 0.15 + 0.8 * b])


COLOURS = [hue(i / NB * 0.85) for i in range(NB)]


def ball_y(i, t):
    f = (t / PERIOD[i]) % 1.0
    return RAD + HEIGHT[i] * 4 * f * (1 - f)


def norm(v):
    return v / np.linalg.norm(v, axis=-1, keepdims=True)


def dot(a, b):
    return np.sum(a * b, axis=-1)


def sky(d):
    up = np.clip(d[:, 1], 0, 1)[:, None]
    horizon = np.array([1.0, 0.62, 0.36])
    zenith = np.array([0.10, 0.17, 0.45])
    c = horizon + (zenith - horizon) * np.sqrt(up)
    glow = np.clip(dot(d, SUN), 0, 1)[:, None]
    return c + (glow ** 48) * np.array([1.0, 0.85, 0.55]) * 1.2 + (glow ** 6) * np.array([0.25, 0.12, 0.0])


def hit_spheres(o, d, centres):
    """Nearest sphere hit for each ray: (t, index); t = inf for none."""
    best = np.full(len(o), np.inf)
    idx = np.full(len(o), -1)
    for k, c in enumerate(centres):
        oc = o - c
        b = dot(oc, d)
        cc = dot(oc, oc) - RAD * RAD
        disc = b * b - cc
        ok = disc > 0
        t = np.where(ok, -b - np.sqrt(np.where(ok, disc, 0)), np.inf)
        t = np.where(t > EPS, t, np.inf)
        closer = t < best
        best = np.where(closer, t, best)
        idx = np.where(closer, k, idx)
    return best, idx


def in_shadow(p, centres):
    t, _ = hit_spheres(p, np.broadcast_to(SUN, p.shape), centres)
    return np.isfinite(t)


def trace(o, d, centres, depth):
    n = len(o)
    col = sky(d)
    ts, si = hit_spheres(o, d, centres)
    tf = np.where(d[:, 1] < -1e-6, -o[:, 1] / np.where(d[:, 1] < -1e-6, d[:, 1], -1), np.inf)
    ball = np.isfinite(ts) & (ts < tf)
    floor = np.isfinite(tf) & ~ball

    if floor.any():
        fo, fd, ft = o[floor], d[floor], tf[floor]
        p = fo + fd * ft[:, None]
        chk = (np.floor(p[:, 0]) + np.floor(p[:, 2])).astype(int) & 1
        base = np.where(chk[:, None] == 1, np.array([0.86, 0.80, 0.70]), np.array([0.22, 0.25, 0.33]))
        lit = ~in_shadow(p + np.array([0, EPS, 0]), centres)
        c = base * (0.38 + 0.75 * SUN[1] * lit[:, None])
        if depth > 0:
            rd = fd * np.array([1, -1, 1])
            c = c * 0.72 + 0.28 * trace(p + np.array([0, EPS, 0]), rd, centres, depth - 1)
        fog = 1 - np.exp(-ft * 0.035)
        c = c + (np.array([1.0, 0.62, 0.36]) - c) * fog[:, None]
        col[floor] = c

    if ball.any():
        bo, bd, bt, bi = o[ball], d[ball], ts[ball], si[ball]
        p = bo + bd * bt[:, None]
        nrm = norm(p - np.array(centres)[bi])
        base = np.array(COLOURS)[bi]
        lit = (~in_shadow(p + nrm * EPS, centres)).astype(float)[:, None]
        diff = np.clip(dot(nrm, SUN), 0, 1)[:, None]
        refl = bd - 2 * dot(bd, nrm)[:, None] * nrm
        spec = np.clip(dot(refl, SUN), 0, 1)[:, None] ** 60
        c = base * (0.22 + 0.9 * diff * lit) + spec * lit * 1.3
        fres = 0.18 + 0.5 * (1 - np.clip(-dot(bd, nrm), 0, 1))[:, None] ** 3
        env = trace(p + nrm * EPS, refl, centres, depth - 1) if depth > 0 else sky(refl)
        c = c * (1 - fres) + env * fres
        col[ball] = c
    return col


def camera(t):
    shot = [s for s in SHOTS if s[0] <= t % LENGTH][-1]
    _, pos, look, fov = shot
    pos, look = np.array(pos, float), np.array(look, float)
    fwd = norm(look - pos)
    right = norm(np.cross(fwd, [0, 1, 0]))
    up = np.cross(right, fwd)
    h = math.tan(math.radians(fov) / 2)
    ys, xs = np.mgrid[0:H, 0:W]
    u = ((xs + 0.5) / W * 2 - 1) * h * (W / H) * 0.9   # C64 pixels are a bit narrower than tall
    v = (1 - (ys + 0.5) / H * 2) * h
    d = norm(fwd + u[..., None] * right + v[..., None] * up).reshape(-1, 3)
    return np.broadcast_to(pos, d.shape).copy(), d


def render(k):
    t = k / FPS
    centres = [np.array([XS[i], ball_y(i, t), 0.0]) for i in range(NB)]
    o, d = camera(t)
    c = trace(o, d, centres, 2)
    c = c / (1 + 0.25 * c)                                   # soft highlights
    img = np.clip(c ** (1 / 1.1) * 255 * 1.12, 0, 255).astype(np.uint8).reshape(H, W, 3)
    return img


def _render_to(args):
    k, out = args
    Image.fromarray(render(k)).save(out / f"frame{k:04d}.png")


# --- sound ------------------------------------------------------------------

RATE = 44100
NOTES = [45, 48, 50, 52, 55, 57, 60, 62, 64]      # A minor pentatonic, MIDI


def sound(seconds):
    n = int(seconds * RATE)
    out = np.zeros(n)
    tt = np.arange(int(1.2 * RATE)) / RATE
    for i in range(NB):
        f = 440 * 2 ** ((NOTES[i] + 12 - 69) / 12)
        # marimba-ish: fundamental, a quick fourth partial and a click
        tone = (np.sin(2 * np.pi * f * tt) * np.exp(-tt * 5.5)
                + 0.35 * np.sin(2 * np.pi * f * 3.93 * tt) * np.exp(-tt * 22))
        tone[:60] += np.random.default_rng(i).uniform(-0.6, 0.6, 60) * np.linspace(1, 0, 60)
        loud = 0.55 + 0.45 * HEIGHT[i] / max(HEIGHT)
        t = 0.0
        k = 0
        while True:
            t = k * PERIOD[i]
            if t >= seconds - 1e-9:
                break
            s = int(round(t * RATE))
            m = min(len(tone), n - s)
            out[s:s + m] += tone[:m] * loud
            k += 1
    # a quiet drone on A and E, breathing over 8 seconds
    ts = np.arange(n) / RATE
    swell = 0.6 + 0.4 * np.sin(2 * np.pi * ts / 8)
    out += 0.12 * swell * (np.sin(2 * np.pi * 110 * ts) + 0.6 * np.sin(2 * np.pi * 164.8 * ts))
    out = np.tanh(out * 0.55)
    return out / np.max(np.abs(out)) * 0.95


def write_wav(path, x):
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("outdir", type=Path)
    ap.add_argument("--seconds", type=float, default=LENGTH, help="length (default: the whole loop)")
    ap.add_argument("--jobs", type=int, default=os.cpu_count())
    args = ap.parse_args()
    args.outdir.mkdir(parents=True, exist_ok=True)
    frames = int(round(args.seconds * FPS))
    todo = [(k, args.outdir) for k in range(frames) if not (args.outdir / f"frame{k:04d}.png").exists()]
    if todo:
        with Pool(args.jobs) as pool:
            pool.map(_render_to, todo, chunksize=4)
    write_wav(args.outdir / "sound.wav", sound(frames / FPS))
    print(f"{frames} frames and sound.wav in {args.outdir}")


if __name__ == "__main__":
    main()
