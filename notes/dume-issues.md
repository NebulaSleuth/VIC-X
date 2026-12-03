# Dume: what a Doom-format engine on VIC-X v1 turned up

Dume (`demos/dume.s`) is a first-person engine of its own for Doom-format
maps, written against VIC-X v1 as it runs today (VIC-X `main` at 23d1dde,
the TRX64 port on the Commodore 64 Ultimate, the VICE fork). It plays
E1M1 of the free Freedoom data. This note lists every problem the work ran
into, in the core, the spec, the emulator, the tools and the demo itself,
then the frame rates and what would help most.

How it draws (details in the source's header): the 6502 walks the BSP
front to back, culls by bounding boxes, fetches each subsector's segs from
XRAM with the REU, and for each screen column writes records: a fill for
each floor or ceiling span, a scaled copy for each piece of wall (a
texture column in XRAM to a column of a 160x200 8-bit bitmap). At the end
of a frame two 2D DMA transfers scatter the records into a fill list and a
piece list in VRAM, and two DMA_CMD writes run them into a back buffer.
`tools/dume_model.py` is the same engine in Python; the 6502 engine was
checked against it record for record.

## Frame rates

The fixed 64-frame camera path through the first rooms of E1M1, timed with
VIC-X's frame counter; times from CIA 1's timers (microseconds). C64U:
60 Hz, turbo through "U64 Turbo Registers" and `$D031`.

| Where | `$D031` | fps | 6502 per frame | waiting for lists | waiting to show | scatter + start |
|---|---|---|---|---|---|---|
| C64U, first build | $00 | 0.38 | 3064 ms | 0.5 ms | 9.0 ms | 2.2 ms |
| C64U, first build | $0F | 16.99 | 57.0 ms | 1.2 ms | 9.9 ms | 1.1 ms |
| C64U, first build | $8F | 17.78 | 54.1 ms | 1.2 ms | 9.7 ms | 1.1 ms |
| C64U, current build | $00 | 0.45 | 2596 ms | 0.4 ms | 0.4 ms | 2.4 ms |
| C64U, current build | $0F | 22.86 | 48.7 ms | 1.2 ms | 0.1 ms | 1.2 ms |
| C64U, current build | $8F | 24.00 | 46.4 ms | 1.2 ms | 0.0 ms | 1.2 ms |
| VICE, current build | (1 MHz) | 0.38 | 2596 ms | 0.5 ms | 0.4 ms | 6.6 ms |

Per frame on the path: 68 BSP nodes, 44 subsectors, 138 segs (62 drawn),
631 columns, 150 fill and 289 scaled-copy descriptors (up to about 420 and
240 on the busiest frames).

Between the builds: faster log/exp routines, wall rows stepped across the
columns, a vertex cache, and three frame buffers with a start-of-frame IRQ
flip (which removed the ~10 ms wait for the frame boundary).

### Where the time goes

The 6502 is the whole cost: the DMA engine finishes both lists long before
the next frame's records are ready (1.2 ms of waiting at 24 fps). From
VICE's CPU history over several frames (cycles, at 1 MHz):

| Part | Share |
|---|---|
| log2 (table) routine | ~17% |
| exp (table) routine | ~10% |
| per-column work besides those (clips, fills, steps of S, u and the rows) | ~30% |
| writing piece records (two 8x16 products each) | ~8% |
| seg set-up (backface, view transform, near clip, projection, steps) | ~20% |
| BSP: side tests and bounding boxes | ~10% |
| subsector fetches (REU), scatter, list start | ~3% |

Turbo gives 56x on this code (2596 ms -> 46.4 ms), against about 60x for
plain RAM work.

## Issues

Each: what was expected, what happened, how to see it, and whose it is.

### 1. Scaled copy cannot start part-way into a texel (spec, HDL)
- Expected: a wall column whose top row falls at texel 37.6 starts 0.6 of
  the way into texel 37.
- Happened: the scaled copy always starts on a whole source row
  (`(r * ystep) >> 8`), so every column is shifted by its own dropped
  fraction, up to a whole texel; horizontal lines in the textures zig-zag
  from column to column, worst on near walls.
- See: any wall close up in Dume; `tools/dume_model.py demos/build 579 211
  151.4` with and without `--fraction` shows it and its fix side by side.
- Fixed on branches, not yet merged: a start fraction for Y (+28) and X
  (+29) in the reserved descriptor bytes, CAP_BLIT bit 6 (VIC-X branch
  `claude/scaled-start-fraction-46f42c`, commit 940f3f3: HDL, simulation,
  conformance test t36; VICE fork branch `vicx-scaled-fraction`, commit
  098319b17). Dume writes the Y fraction when the bit is set: on that VICE
  build its records match the model's (`--fraction`) and the near-wall
  view of the camera path draws straight texture lines where the v1 build
  zig-zags. TRX64 port: branch `vicx-scaled-fraction` (8003489, 8899a40,
  0a79eb0). On the C64U, CAP_BLIT reads $5F, t04 and t34-t36 pass, Dume
  turns the fractions on, and near walls looked straight on the screen.

### 2. Scaled copy cannot wrap the source (spec)
- Expected: a 128-texel texture repeated down a 300-unit wall.
- Happened: the copy reads straight on past the end of the column, into the
  next one. Dume's converter stores each column long enough for the
  tallest wall it is used on, which costs 40% more texture memory (430 KB
  instead of 308 KB a shade for E1M1, at half size).
- Would help: a source row modulo (a power of two would do) for the
  scaled copy.

### 3. No remap on the scaled copy, so light needs copies (spec)
- Expected: one copy of each texture, shaded through a colour table per
  light level (the remap operation does exactly that, but not scaled).
- Happened: Dume keeps pre-shaded copies; three fit in a 2 MB REU, so
  there are three light levels where Doom-format maps expect 32.
- Would help: a remap table address on the scaled copy (a "scaled remap"),
  or a remap pass the scaled copy can feed.

### 4. The scaled copy's transparent value cannot be switched off (spec)
- Expected: an opaque scaled copy for walls.
- Happened: the scaled copy is always masked; the converter has to find a
  palette entry no texture uses (255 in Freedoom E1M1; it would have to
  remap one if every entry were used).
- Would help: a flag for an unmasked scaled copy.

### 5. Every VIC-X register access in turbo costs a 1 MHz cycle (core)
- Expected: register accesses at the turbo CPU's speed, as RAM is.
- Happened: about 1 us each. In Dume this is only ~800 accesses a frame
  (~2%), but anything that streams through the data ports is held to
  about 1 MB/s whatever the turbo setting.
- Would help: the TRX64 core answering `$D040-$D06F` (while unlocked) at
  CPU speed; it is inside the FPGA, not on the C64 bus. Mind the VIC-II
  mirrors while locked, and the unlock sequence (whose conformance check
  also fails in turbo).

### 6. DMA from C64 RAM stops the turbo CPU at 1 MHz rates (core, spec)
- Expected: per the spec, a byte per CPU cycle.
- Happened: the scatter (about 7 KB of records a frame) halts the turbo CPU
  for 1.2 ms; at 1 MHz it takes 2.4 ms on the C64U and 6.6 ms in VICE.
- See: the "scatter + start" column above.
- Notes: the C64U is faster than the spec's "one byte per cycle" at
  1 MHz, VICE slower (issue 13). The spec could say what turbo does.

### 7. A busy DMA engine ignores DMA_CMD; no queue, no list chaining (spec)
- Expected: start the fill list and the piece list with one command.
- Happened: the second start must wait for the first list to finish; Dume
  polls DMA_CMD from the BSP walk to start the piece list in time.
- Would help: a "continue at list address" descriptor op, or a small
  command queue. Four register descriptors are also tight: the scatter
  uses all four, so subsector fetches go through the REU instead.

### 8. Layer base changes take effect at the next line (spec)
- Expected: a way to flip buffers without waiting or tearing.
- Happened: a base written mid-frame tears, so the first build waited for
  the frame counter to change (~10 ms a frame at 17 fps). Dume now uses
  three buffers and the start-of-frame IRQ (`IRQ_EN` bit 2), writing the
  base through port 1 so the main program can keep port 0.
- Would help: a base latched at the next frame start (a "pending base").

### 9. The frame counter is 8 bits (spec) and demo.inc's FPS readout wraps (tools)
- Expected: time slow frames with `FRAME`.
- Happened: it wraps every 4.3 s at 60 Hz (5.1 s at 50 Hz); a frame that
  takes longer loses 256 frames. Dume reads it on every BSP node to keep
  count. `demo.inc`'s readout (16 frames over 8 bits) shows nonsense under
  about 4 fps ("FPS 4" at 0.3 fps).
- Would help: a 16-bit frame counter; `demo.inc` counting through wraps.

### 10. XRAM windows do not work in turbo (core, known)
- Dume never reads XRAM through windows: subsectors (44 a frame) and the
  collision grid come in by REU DMA, which works at all speeds. The REU's
  DMA and VIC-X's lists ran side by side without trouble on the C64U and
  in VICE.

### 11. 64 KB of C64 RAM is the real limit on maps (demo)
- The RAM image (tables 14 KB, BSP nodes 15 KB, sectors, textures) is
  30 KB, the program 14 KB, the frame's records 9 KB; E1M1 fits, E1M2 (1103
  nodes, 24 KB) does not. Nodes could move to XRAM and be fetched like
  subsectors, at a DMA per node.
- `demo.inc` fixed the loader's buffers at `$3000`/`$6000`, which held the
  program to `$3F00`; `LD_OUT` can now be set by a demo (Dume puts both
  buffers in its RAM image's room, used only before the image is copied
  in), and `build.py` takes a per-demo linker config (`lib/<demo>.cfg`).

### 12. No screenshot of VIC-X's picture from the C64U (core, tools)
- Expected: a remote screenshot to check what the board draws.
- Happened: the Ultimate's video stream (`tools/u64grab.py`, the TRX64
  repo's `stream_shot.py`) carries the VIC-II's 4-bit colour indices, not
  the mixed 8-bit output. Dume's records were checked in VICE instead.

### 13. VICE differs from the board (emulator)
- The fork's main checkout (`D:\Repos\vice-vicx`) is on its `vicx-v2`
  branch, so `build.py --check` and these runs used a v2 emulator; v1 code
  runs the same there, but a v1-only check needs a v1 build.
- No turbo (known), so frame rates there are the 1 MHz ones.
- DMA from C64 RAM takes longer than on the C64U (issue 6: 6.6 ms against
  2.4 ms for the same scatter at 1 MHz).
- The monitor's `prof flat` printed every entry as 13 us and 0%; `chis`
  (CPU history, with cycle stamps) worked and gave the profile above.
- `bsave` inside a `command` string fails on a Windows path with
  backslashes; a relative path works.

### 14. build.py: big data (tools)
- Dume's data is 1.4 MB: the progress bar's 223-block limit (8 KB blocks)
  allows it, a D81 holds it packed (476 KB), but larger data would stop
  the build; `build.py` now leaves the disk image out (REU image only)
  when the data is too big for a 1581 disk.

### 15. Worked as hoped (spec)
- A 2D DMA copy with source stride 0 replicates a 32-byte template into
  every list slot (Dume's list set-up), on the C64U and in VICE. The spec
  could say so.
- 2D copies from C64 RAM with a destination stride of 32 scatter records
  straight into descriptor lists: the 6502 writes 8-13 bytes per
  descriptor, not 32, and no register access per descriptor.

### 16. Open: one stale band in VICE (demo)
- A screenshot taken just as the benchmark ended showed an 18-column band
  of an older frame; the frames after it were all right and it did not
  come back. Not seen on the board (which cannot be screenshotted, issue
  12).

## What would help most

1. The v2 maths unit: products and quotients are most of the 6502's work
   (log/exp tables alone are over a quarter of it).
2. The scaled copy: start fractions (done on branches), a source modulo, a remap
   table, an unmasked mode.
3. A pending layer base, list chaining or a DMA queue, and more register
   descriptors.
4. A faster register path and XRAM windows in turbo on the TRX64 port.
5. A 16-bit frame counter.
