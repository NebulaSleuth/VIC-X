#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman

"""gen_video.py - render the footage for the `video' demo: frames and sound.

A small numpy raytracer draws nine glossy balls bouncing in a row on a
reflective checkerboard at sunset, filmed from six camera shots.  Ball i
bounces 24 + i times in the 48-second clip (its period and height follow
from one gravity), so the row starts in step, drifts through waves and
patterns, and lands in step again as the clip loops.  Every bounce plays a
note on the SID, a pentatonic step per ball, over a bass line (A minor, F,
C, G; --bass picks its style):
the music is made from the same bounce times as the pictures, so any drift
between picture and sound would show.

  python gen_video.py OUTDIR [--seconds 48] [--fps 25|30] [--jobs N] [--bass STYLE]

writes OUTDIR/frame0000.png ... (320x200, 25 per second) and
OUTDIR/music.bin, the SID's 25 registers once a PAL frame (32 bytes each,
two per video frame).  With --fps 30 it is the cut for NTSC machines: 30
pictures a second and the registers 60 times a second (once an NTSC
frame), with the SID's frequencies worked out for the NTSC clock.
Everything is computed here: the footage is original and free to ship.
Needs numpy and Pillow.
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


def render(k, fps=FPS):
    t = k / fps
    centres = [np.array([XS[i], ball_y(i, t), 0.0]) for i in range(NB)]
    o, d = camera(t)
    c = trace(o, d, centres, 2)
    c = c / (1 + 0.25 * c)                                   # soft highlights
    img = np.clip(c ** (1 / 1.1) * 255 * 1.12, 0, 255).astype(np.uint8).reshape(H, W, 3)
    return img


def _render_to(args):
    k, out, fps = args
    Image.fromarray(render(k, fps)).save(out / f"frame{k:04d}.png")


# --- sound ------------------------------------------------------------------
# A SID register stream: the 25 registers ($D400-$D418) once a PAL frame (50
# a second, two per video frame), 32 bytes a frame, as the Big world demo
# plays its music.  Voices 1 and 2 play the bounces, voice 3 a bass line.
# set_rate(30) makes it the NTSC cut's: 60 a second, the NTSC clock.

TICKS = 50                                          # stream frames a second (PAL)
CLOCK = 985248                                      # the SID's clock (PAL)
CLOCKS = {25: 985248, 30: 1022727}                  # by pictures a second: PAL, NTSC
NOTES = [57, 60, 62, 64, 67, 69, 72, 74, 76]        # A minor pentatonic, MIDI, one per ball
BOUNCE_AD, BOUNCE_SR = 0x08, 0x08                   # attack 0, decay 8 to nothing: a struck note
HR = 2                                              # frames a voice is off before each note (40 ms)
MIN_SOUND = 4                                       # frames a note sounds before its voice is taken (80 ms)
HOLD = 0.5                                          # seconds the bass holds its note under a chord


# --- bass lines (voice 3), all over the chords A minor, F, C, G ---------------
# Each style gives its notes as (start, length, MIDI) in seconds and its
# sound: waveform, ADSR, the share of each note the gate is on, and the
# pulse width (a function of the time, for a slow sweep).

ROOTS = [33, 29, 36, 31]                            # A1, F1, C2, G1
MINOR = {33}                                        # A minor; the others major


def chord_at(sec, per):
    """The root of the chord at `sec' when each lasts `per' seconds, the next one's, and its third."""
    k = int(sec / per) % len(ROOTS)
    r = ROOTS[k]
    return r, ROOTS[(k + 1) % len(ROOTS)], 3 if r in MINOR else 4


def bass_eighths(seconds):
    """Eighths in a 2-second bar (rests on 2 and 5), the chord every 4 s."""
    pat = [0, None, 0, 12, None, 0, 7, 12]
    out = []
    for e in range(int(seconds / 0.25)):
        r, _, _ = chord_at(e * 0.25, 4)
        if pat[e % 8] is not None:
            out.append((e * 0.25, 0.25, r + pat[e % 8]))
    return out


def bass_walk(seconds):
    """A walking bass: quarter notes, root, fifth, octave, then a half step
    below the next chord's root; a chord every 2 s."""
    out = []
    for q in range(int(seconds / 0.5)):
        r, nxt, _ = chord_at(q * 0.5, 2)
        r += 12
        nxt += 12
        step = q % 4
        m = [r, r + 7, r + 12, nxt - 1 if nxt > r else nxt + 1][step]
        out.append((q * 0.5, 0.5, m))
    return out


def bass_pad(seconds):
    """Slow: the root for 2 s, then the fifth for 2 s, a chord every 4 s,
    swelling in and out."""
    out = []
    for h in range(int(seconds / 2)):
        r, _, _ = chord_at(h * 2, 4)
        out.append((h * 2, 2, r + 12 + (7 if h % 2 else 0)))
    return out


def bass_arp(seconds):
    """A broken chord in eighths, root, fifth, octave, tenth and back, a
    chord every 2 s."""
    out = []
    for e in range(int(seconds / 0.25)):
        r, _, third = chord_at(e * 0.25, 2)
        out.append((e * 0.25, 0.25, r + 12 + [0, 7, 12, 12 + third, 12, 7, 0, 7][e % 8]))
    return out


def bass_groove(seconds):
    """Syncopated: eighths grouped 3 + 3 + 2 (root, root, octave, fifth),
    a chord every 4 s."""
    out = []
    for b in range(int(seconds / 2)):
        r, _, _ = chord_at(b * 2, 4)
        for at, ln, st in ((0, 3, 0), (3, 3, 0), (6, 1, 12), (7, 1, 7)):
            out.append((b * 2 + at * 0.25, ln * 0.25, r + st))
    return out


#  style: (notes, waveform, AD, SR, gate share, pulse width over time)
BASS_STYLES = {
    "eighths": (bass_eighths, 0x40, 0x06, 0x64, 2 / 3, lambda t: 0x500 + 0x300 * math.sin(2 * math.pi * t / 6)),
    "walk": (bass_walk, 0x40, 0x0A, 0x40, 0.85, lambda t: 0x800),
    "pad": (bass_pad, 0x40, 0x9A, 0x89, 0.95, lambda t: 0x800 + 0x600 * math.sin(2 * math.pi * t / 4)),
    "arp": (bass_arp, 0x20, 0x06, 0x00, 0.7, lambda t: 0x800),
    "groove": (bass_groove, 0x40, 0x08, 0xA6, 0.8, lambda t: 0x300 + 0x100 * math.sin(2 * math.pi * t / 8)),
}
BASS_DEFAULT = "arp"


def bass_regs(regs, style, holds=()):
    """Voice 3's registers for a bass style, with a hard restart (gate off,
    ADSR 0, HR frames) before each note whose gate was still on.  At each
    tick in `holds' (where several balls land at once, always on a chord
    change) the note there is held for HOLD seconds, the notes it covers
    left out: the bass under the bounces' chord."""
    fn, wave, ad, sr, share, pwf = BASS_STYLES[style]
    n = len(regs)
    notes = fn(n / TICKS)
    for h in holds:
        at = [j for j, (a, _, _) in enumerate(notes) if round(a * TICKS) == h]
        if at:
            a, ln, m = notes[at[0]]
            notes = [nt for nt in notes if not a < nt[0] < a + HOLD - 1e-6]
            notes[at[0]] = (a, max(ln, HOLD), m)
    starts = [round(a * TICKS) for a, _, _ in notes]
    for j, (a, ln, m) in enumerate(notes):
        t0 = starts[j]
        t1 = starts[j + 1] if j + 1 < len(notes) else n
        on = min(t0 + max(1, round(ln * share * TICKS)), t1 - HR)
        f = sid_freq(m)
        for u in range(t0, min(t1, n)):
            r = regs[u]
            r[14], r[15] = f & 0xFF, f >> 8
            pw = int(pwf(u / TICKS)) & 0xFFF
            r[16], r[17] = pw & 0xFF, pw >> 8
            r[18] = wave | (1 if u < on else 0)
            r[19], r[20] = (ad, sr) if u < t1 - HR else (0, 0)


def set_rate(fps):
    """The stream for a cut of `fps' pictures a second: two stream frames
    a picture, the SID clock of the machine that plays it, the hard restart
    no shorter in time than at 50 a second, and a voice taken again as soon
    after its note (120 ms from one note's restart to the next)."""
    global TICKS, CLOCK, HR, MIN_SOUND
    TICKS = 2 * fps
    CLOCK = CLOCKS[fps]
    HR = math.ceil(0.04 * TICKS)
    MIN_SOUND = round(0.12 * TICKS) - HR


def sid_freq(midi):
    return round(440 * 2 ** ((midi - 69) / 12) * 2 ** 24 / CLOCK)


def bounce_events(seconds):
    """(tick, ball) for every bounce, as the pictures show them."""
    ev = []
    for i in range(NB):
        k = 0
        while k * PERIOD[i] < seconds - 1e-9:
            ev.append((round(k * PERIOD[i] * TICKS), i))
            k += 1
    return sorted(ev)


def bounce_plan(seconds):
    """Which voice plays which bounce: [(tick, voice, ball)], and the
    number of bounces not heard.  Voices 0 and 1 play the bounces; where
    three or more balls land at once they play a C if one lands (with the
    bass's A under it and the top note, an A minor chord), else the lowest,
    and the highest.  Before a note its voice is off for HR frames (the hard restart), and a
    note sounds for at least MIN_SOUND frames before its voice is taken."""
    start = [-99, -99]
    by_tick = {}
    for t, i in bounce_events(seconds):
        by_tick.setdefault(t, []).append(i)
    plan, heard = [], 0
    for t in sorted(by_tick):
        balls = sorted(by_tick[t])
        play = balls
        if len(balls) > 1:
            cs = [i for i in balls[:-1] if NOTES[i] % 12 == 0]
            play = [cs[0] if len(balls) >= 3 and cs else balls[0], balls[-1]]
        for i in play:
            free = [v for v in (0, 1) if start[v] <= t - HR - MIN_SOUND]
            if not free:
                continue
            v = min(free, key=lambda v: start[v])
            start[v] = t
            plan.append((t, v, i))
            heard += 1
    return plan, len(bounce_events(seconds)) - heard


def music(seconds, bass=BASS_DEFAULT):
    """The stream for `seconds' (bytes) and how many bounces it plays and
    drops.  bass: a style from BASS_STYLES, or None to leave voice 3 out of
    it (to listen to the bounces)."""
    n = round(seconds * TICKS)
    regs = [bytearray(25) for _ in range(n)]
    for r in regs:
        r[0x18] = 0x0F                              # volume 15, no filter
    if bass:
        clusters = {}
        for t, _ in bounce_events(seconds):
            clusters[t] = clusters.get(t, 0) + 1
        bass_regs(regs, bass, [t for t, k in clusters.items() if k >= 3])
    # the bounces.  Before a note at tick t its voice is off for HR frames
    # with ADSR 0 (the hard restart: the envelope's rate counter must come
    # round to the fast rates, or the SID can hold the attack back by up to
    # 33 ms), still at the old pitch; at t a frame of pulse for the strike,
    # then triangle.
    plan, dropped = bounce_plan(seconds)

    def note(o, t, end, f):
        for u in range(max(0, t - HR), min(t, n)):
            r = regs[u]
            r[o + 4] &= 0xFE
            r[o + 5] = r[o + 6] = 0x00
        for u in range(t, min(end, n)):
            r = regs[u]
            r[o], r[o + 1] = f & 0xFF, f >> 8
            r[o + 2], r[o + 3] = 0x00, 0x04         # pulse width 25%
            r[o + 5], r[o + 6] = BOUNCE_AD, BOUNCE_SR
            r[o + 4] = 0x41 if u == t else 0x11

    for v in (0, 1):
        notes = [(t, i) for t, vv, i in plan if vv == v]
        for j, (t, i) in enumerate(notes):
            end = notes[j + 1][0] - HR if j + 1 < len(notes) else n
            note(7 * v, t, end, sid_freq(NOTES[i]))
    out = b"".join(bytes(r) + bytes(7) for r in regs)
    return out, len(bounce_events(seconds)) - dropped, dropped


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("outdir", type=Path)
    ap.add_argument("--seconds", type=float, default=LENGTH, help="length (default: the whole loop)")
    ap.add_argument("--fps", type=int, choices=sorted(CLOCKS), default=FPS,
                    help="pictures a second: 25 (PAL, the default) or 30 (the NTSC cut)")
    ap.add_argument("--jobs", type=int, default=os.cpu_count())
    ap.add_argument("--bass", choices=BASS_STYLES, default=BASS_DEFAULT, help="the bass line's style")
    args = ap.parse_args()
    args.outdir.mkdir(parents=True, exist_ok=True)
    frames = int(round(args.seconds * args.fps))
    todo = [(k, args.outdir, args.fps) for k in range(frames) if not (args.outdir / f"frame{k:04d}.png").exists()]
    if todo:
        with Pool(args.jobs) as pool:
            pool.map(_render_to, todo, chunksize=4)
    set_rate(args.fps)
    mus, played, dropped = music(frames / args.fps, args.bass)
    (args.outdir / "music.bin").write_bytes(mus)
    print(f"{frames} frames and music.bin in {args.outdir} ({played} bounces played, {dropped} dropped)")


if __name__ == "__main__":
    main()
