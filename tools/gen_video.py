#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""gen_video.py - render the footage for the `video' demo: frames and sound.

A small numpy raytracer draws nine glossy balls bouncing in a row on a
reflective checkerboard at sunset, filmed from six camera shots.  Ball i
bounces 24 + i times in the 48-second clip (its period and height follow
from one gravity), so the row starts in step, drifts through waves and
patterns, and lands in step again as the clip loops.  Every bounce plays a
note on the SID, a pentatonic step per ball, over a bass line (A, F, C, G):
the music is made from the same bounce times as the pictures, so any drift
between picture and sound would show.

  python gen_video.py OUTDIR [--seconds 48] [--jobs N]

writes OUTDIR/frame0000.png ... (320x200, 25 per second) and
OUTDIR/music.bin, the SID's 25 registers once a PAL frame (32 bytes each,
two per video frame).  Everything is computed here: the
footage is original and free to ship.  Needs numpy and Pillow.
"""

import argparse
import math
import os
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
# A SID register stream: the 25 registers ($D400-$D418) once a PAL frame (50
# a second, two per video frame), 32 bytes a frame, as the Big world demo
# plays its music.  Voices 1 and 2 play the bounces, voice 3 a bass line.

TICKS = 50                                          # stream frames a second (PAL)
PAL_CLOCK = 985248
NOTES = [57, 60, 62, 64, 67, 69, 72, 74, 76]        # A minor pentatonic, MIDI, one per ball
CHORDS = [33, 29, 36, 31]                           # bass roots, MIDI: A, F, C, G, 4 s each
BASS = [0, None, 0, 12, None, 0, 7, 12]             # eighths of a 2-second bar, semitones over the root
BOUNCE_AD, BOUNCE_SR = 0x08, 0x08                   # attack 0, decay 8 to nothing: a struck note
HR = 2                                              # frames a voice is off before each note
MIN_SOUND = 4                                       # frames a note sounds before its voice is taken
ARP = 3                                             # notes in a voice's arpeggio where balls land together
BASS_AD, BASS_SR = 0x06, 0x64


def sid_freq(midi):
    return round(440 * 2 ** ((midi - 69) / 12) * 2 ** 24 / PAL_CLOCK)


def bounce_events(seconds):
    """(tick, ball) for every bounce, as the pictures show them."""
    ev = []
    for i in range(NB):
        k = 0
        while k * PERIOD[i] < seconds - 1e-9:
            ev.append((round(k * PERIOD[i] * TICKS), i))
            k += 1
    return sorted(ev)


def spread(balls, k):
    """Up to k of the balls, evenly from lowest to highest."""
    if len(balls) <= k:
        return list(balls)
    return [balls[round(j * (len(balls) - 1) / (k - 1))] for j in range(k)]


def bounce_plan(seconds):
    """Which voice (0 or 1) plays which bounces: [(tick, voice, balls)],
    and the number of bounces not heard.  A voice plays one ball's note,
    or, where three or more land at once, an arpeggio of up to ARP of
    them (a note a frame, heard as a chord): the lower half on one voice,
    the upper half on the other.  Before a note its voice is off for HR
    frames (the hard restart), and a note sounds for at least MIN_SOUND
    frames before its voice is taken for another."""
    start = [-99, -99]
    by_tick = {}
    for t, i in bounce_events(seconds):
        by_tick.setdefault(t, []).append(i)
    plan, dropped = [], 0
    for t in sorted(by_tick):
        balls = sorted(by_tick[t])
        free = sorted((v for v in (0, 1) if start[v] <= t - HR - MIN_SOUND), key=lambda v: start[v])
        if not free:
            dropped += len(balls)
            continue
        if len(balls) == 1:
            parts = [balls]
        elif len(balls) == 2 or len(free) == 1:
            parts = [[b] for b in balls] if len(free) == 2 else [spread(balls, ARP)]
        else:
            h = (len(balls) + 1) // 2
            parts = [spread(balls[:h], ARP), spread(balls[h:], ARP)]
        for v, part in zip(free, parts):
            start[v] = t
            plan.append((t, v, part))
        heard = {b for _, part in zip(free, parts) for b in part}
        dropped += len(balls) - len(heard)
    return plan, dropped


def music(seconds, bass=True):
    """The stream for `seconds' (bytes) and how many bounces it plays and
    drops.  bass=False leaves voice 3 silent (to listen to the bounces)."""
    n = round(seconds * TICKS)
    regs = [bytearray(25) for _ in range(n)]
    for r in regs:
        r[0x18] = 0x0F                              # volume 15, no filter
    # voices 1 and 2: the bounces.  Before a note at tick t its voice is off
    # for HR frames with ADSR 0 (the hard restart: the envelope's rate
    # counter must come round to the fast rates, or the SID can hold the
    # attack back by up to 33 ms), still at the old pitch; at t a frame of
    # pulse for the strike, then triangle.
    plan, dropped = bounce_plan(seconds)
    for v in (0, 1):
        o = 7 * v
        notes = [(t, part) for t, vv, part in plan if vv == v]
        for j, (t, part) in enumerate(notes):
            end = notes[j + 1][0] - HR if j + 1 < len(notes) else n
            fs = [sid_freq(NOTES[i]) for i in part]
            for u in range(t, min(end, n)):
                f = fs[(u - t) % len(fs)]
                r = regs[u]
                r[o], r[o + 1] = f & 0xFF, f >> 8
                r[o + 2], r[o + 3] = 0x00, 0x04         # pulse width 25%
                r[o + 5], r[o + 6] = BOUNCE_AD, BOUNCE_SR
                r[o + 4] = 0x41 if u == t else 0x11
            for u in range(max(0, end), min(end + HR, n) if j + 1 < len(notes) else 0):
                r = regs[u]
                r[o + 2], r[o + 3] = 0x00, 0x04         # the old pitch while it dies away
                r[o + 4] = 0x10
                r[o + 5] = r[o + 6] = 0x00
                r[o], r[o + 1] = regs[u - 1][o], regs[u - 1][o + 1]
    # voice 3: the bass, eighths of a 2-second bar, the chord every 4 s;
    # gate on for two thirds of each eighth
    for u in range(n if bass else 0):
        sec = u / TICKS
        root = CHORDS[int(sec / 4) % len(CHORDS)]
        e = int(sec / 0.25)
        step = BASS[e % 8]
        e0 = round(e * 0.25 * TICKS)
        e1 = round((e + 1) * 0.25 * TICKS)
        r = regs[u]
        r[19], r[20] = BASS_AD, BASS_SR
        pw = 0x500 + round(0x300 * math.sin(2 * math.pi * sec / 6))
        r[16], r[17] = pw & 0xFF, pw >> 8
        if step is None:
            r[18] = 0x40
            continue
        f = sid_freq(root + step)
        r[14], r[15] = f & 0xFF, f >> 8
        r[18] = 0x41 if u < e0 + (e1 - e0) * 2 // 3 else 0x40
    out = b"".join(bytes(r) + bytes(7) for r in regs)
    return out, len(bounce_events(seconds)) - dropped, dropped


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
    mus, played, dropped = music(frames / FPS)
    (args.outdir / "music.bin").write_bytes(mus)
    print(f"{frames} frames and music.bin in {args.outdir} ({played} bounces played, {dropped} dropped)")


if __name__ == "__main__":
    main()
