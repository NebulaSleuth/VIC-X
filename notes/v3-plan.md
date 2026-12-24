# VIC-X v3: plan and register allocations

**Naming, 2026-12-22.** Until that day this plan was called v2 and covered
everything below. Two of its features, the maths unit (X6) and the
no-badlines bit (X8), were then released as VIC-X v2.0 together with what
they need: VERSION `$02`, CAP_FEAT bit 7, CAP_FEAT2 and STATUS2
([v2.md](v2.md)). The rest is v3: hires layers (X1), 2-bit bitmaps (X2),
text layers (X3), opaque colour 0 (X4), the pixel blitter (X5), port
offsets (X7) and the Kawari front-end. The register map is unchanged by
the split, the HDL and the VICE model hold all of it, and a build chooses
its features with CAP_FEAT2 and CAP_FEAT bit 6. Where this text says v3 it
may be describing work done under the old name. A v3 release will read
VERSION `$03`.

Draft 2, 2026-11-25. Register map approved 2026-11-25; steps 1-4 are in
VICE and the HDL, steps 5-6 (X1) too (section 5); the X1 design is in section 6. Branches: `v3` here (spec notes, tests, the HDL in
`hdl/`), `vicx-v3` in `vice-vicx` (the emulator) and `vicx-v3` in
`C64X_MiSTer` (the core's integration; the VIC-X HDL itself comes from
`../VIC-X/hdl`). All three start from the published v1 and were named
`v2` and `vicx-v2` until 2026-12-22.

The plan adds the optional features X1-X8 from
[basic-extension.md](basic-extension.md) section 12.3, a BASIC install by
the host (section 1.4, in place of basic-extension.md's install from XRAM
in section 11), and later the Kawari front-end (section 12.4). Every addition has a capability bit, so v1 programs and
small builds are unaffected. The software parts (VIC-X BASIC, VX80, the
cartridge) are not hardware and are not in this plan.

The register map in section 1 was approved on 2026-11-25. Once programs
use these addresses, they are hard to change.

## 1. Register allocations (proposed)

### 1.1 Direct registers

Today `$D05C-$D06E` are reserved and read `$FF` (spec, "Direct registers";
`tests/t04_id_caps.s` checks this). The plan takes 15 of those 19 bytes
(v2.0: CAP_FEAT2, the maths registers and STATUS2, 11 of them).

| Address | Name | R/W | Meaning |
|---------|------|-----|---------|
| `$D05C` | CAP_FEAT2 | R | Feature bits (v2: 5 and 7; v3: the rest): 0 hires layers (X1), 1 2-bit bitmap (X2), 2 text layer (X3), 3 opaque colour 0 (X4), 4 pixel blitter (X5), 5 maths unit (X6), 6 port offsets (X7), 7 no-badlines bit (X8) |
| `$D05D` | P0_OFS | R/W | Port 0 offset, 0-255 (X7) |
| `$D05E` | P0_ODATA | R/W | Read or write at port 0's address + P0_OFS. Neither the address nor the offset moves |
| `$D05F` | P1_OFS | R/W | Port 1 offset (X7) |
| `$D060` | P1_ODATA | R/W | As P0_ODATA, for port 1 |
| `$D061-$D062` | MATH_A | R/W | Operand A, 16 bits, low byte first (X6) |
| `$D063-$D064` | MATH_B | R/W | Operand B, 16 bits |
| `$D065` | MATH_OP | R/W | Write starts an operation: 0 unsigned multiply, 1 signed multiply, 2 unsigned divide, 3 signed divide. Read: bit 7 busy, bit 0 divide by zero |
| `$D066-$D069` | MATH_R | R | Multiply: the 32-bit product, low byte first. Divide: quotient (`$D066-67`), then remainder (`$D068-69`) |
| `$D06A` | STATUS2 | R | No bits defined yet (bit 0 was the XRAM install's result, dropped 2026-11-28, section 1.4); reads 0 |
| `$D06B-$D06E` | | | Still reserved, read `$FF` |

Notes:

- The maths unit is direct registers rather than register-space bytes, so
  a multiply is five stores, and the result is read with ordinary loads.
  Through a port it would cost an address set-up each time.
- A divide is sequential in hardware (16 steps). At the cores' clock it
  finishes long before the CPU's next access, so the busy bit is there for
  the spec's sake and for slow implementations.
- MATH_A and MATH_B keep their values, so repeated operations by the same
  operand only need one new operand.
- Divide by zero: quotient `$FFFF`, remainder A, MATH_OP bit 0 set. The
  next operation clears the bit.
- Signed divide truncates toward zero, and the remainder takes A's sign
  (as C does). `$8000 / $FFFF` gives quotient `$8000`, remainder 0.
- Codes 4-255 written to MATH_OP are reserved and do nothing.
- MATH_OP bit 7 (busy): VICE finishes at once. The HDL takes 2 clocks for
  a multiply and 18 for a divide, well under one 6510 cycle at 32 MHz.
  Programs should still test bit 7 before reading MATH_R.
- Px_OFS and the maths registers are cleared by a reset, not by a relock.
- A build without a feature reads `$FF` at that feature's registers, as
  reserved registers do. CAP_FEAT2 and STATUS2 exist in every build from
  v2 on.

### 1.2 Existing registers, new bits

| Register | Bit | Meaning |
|----------|-----|---------|
| VERSION `$D042` | | `$02` for v2 (spec 0.2: major 0, minor 2, as v1 is `$01` for 0.1). A v3 release will read `$03` |
| CAP_FEAT `$D047` | 5 | The v2.1 frame latch, CTRL bit 6 (notes/v2.md). Was "BASIC image present in XRAM", dropped 2026-11-28, section 1.4 |
| CAP_FEAT `$D047` | 6 | Kawari front-end present |
| CAP_FEAT `$D047` | 7 | CAP_FEAT2 is valid. v1 builds read 0 here, so programs check this bit before reading `$D05C`, which reads `$FF` on v1 |
| CTRL `$D048` | 5 | No badlines (X8): the VIC-II's character and bitmap graphics are hidden and its badlines stop (section 1.6). Reads 0 in builds without X8 |
| UNLOCK `$D06F` | | Unchanged from v1. Every value except `$00` and the key bytes is reserved (`$42` was the XRAM install, dropped 2026-11-28, section 1.4) |

### 1.3 Layer setup (32 bytes per layer)

Bytes +0 to +14 are used today. The mode byte's bit 4 is X4 (step 4), bit
7 X1 (step 6), and bits 5-6 = 01 X2 (step 7); bits 5-6 = 10 and 11 (X3) draw
nothing until X3 is built (`VICX_LMODE_*` in `include/vicx.inc`). v1
programs write bits 4-7 as 0, so they see no change.

| Byte | Bits | Meaning |
|------|------|---------|
| +0 | 4 | Opaque colour 0 (X4): colour 0 is drawn as palette entry 0 (or the bank's entry 0) instead of being transparent |
| +0 | 5-6 | Extended mode (X2, X3): 00 the mode in bits 0-1, as in v1; 01 2-bit bitmap (four pixels a byte, the left one in bits 7-6; base and stride as for the other bitmaps, scroll X/Y ignored; bits 0-2 ignored, written as 0); 10 text; 11 1-bit bitmap (with X3: the text layer's pixel path without the character lookup; colours as the text layer's, foreground from +14, background from +15). In a build without the extended mode, the layer draws nothing (decided 2026-11-26) |
| +0 | 7 | Hires (X1): 640 pixels across the 320-pixel window, two per lores pixel. With double width (bit 3) it cancels out to 320. Only with 4-bit bitmaps, 4-bit 16x16 tiles and the extended modes (2-bit and 1-bit bitmaps, text): hires with an 8-bit mode (01, 11) or with 8x8 tiles is reserved and draws nothing (decided 2026-11-26) |
| +14 | 4-5 | 2-bit bitmap: which group of four inside the palette bank (bits 0-3). Pixel value p is entry bank * 16 + group * 4 + p; p = 0 is transparent unless the layer has opaque colour 0 (X4), then entry bank * 16 + group * 4 |
| +15 | | Text: background colour index for cells, 0 = transparent unless bit 4 of +0 is set |
| +16-+18 | | Text: attribute base in VRAM, one byte per cell |
| +19, +20 | | Text: cursor column and row; row 255 = no cursor |
| +21 | | Text: bits 0-2 cursor start line, bits 3-5 end line (in the 8-line cell), bit 6 blink the cursor |
| +22 | | Text: blink period in frames, for the cursor and blinking cells |

**Text layer layout.** The screen matrix is at the base (+2-+4), the
character set (8 bytes per character, 256 characters, 1 bit a pixel) at the
tile base (+5-+7), and the stride (+12-+13) is the row length in cells, for
example 80. The map size byte (+1) is ignored, since 80 is not a power of
two. Scroll X/Y (+8-+11) scroll in pixels, as for tiles.

**Attribute byte**, as in Kawari's text mode: bits 0-3 foreground colour
(entry bank * 16 + colour), bit 4 blink, bit 5 underline (line 7 of the
cell), bit 6 reverse, bit 7 the second character set (tile base + 2 KB).

**Text and 1-bit details** (decided 2026-11-27, step 8):

- **Cells.** A cell is 8 of the layer's pixels wide, so a hires text layer
  has 80 columns across the 320-pixel window. The cell at column c, row r
  of the map (counted from the base, after scroll) has its character at
  base + r * stride + c and its attribute at the attribute base + r *
  stride + c. Mode bits 0-2 are ignored, as for the 2-bit bitmap.
- **Character set.** Read into the layer at the start of each frame
  (raster line 0), 4 KB (both sets) from the tile base in the layer's setup
  at that moment, if the layer is in text mode then; bits 0-2 of the tile
  base are ignored. A change to the set shows from the next frame; a write
  in the first 15 lines of a frame may show a frame later. A raster split
  that moves the tile base keeps the frame's set. (The hardware has a 4 KB
  font cache per layer, filled in the top border: a font byte per cell per
  line would be the 8x8-tile fetch problem again.)
- **Pixels.** A pixel is set by its glyph bit (bit 7 the left pixel), and
  on line 7 by underline. In the blink's hidden phase a blinking cell's
  pixels are clear; then reverse inverts them, and the cursor inverts them
  on its lines. Set pixels are entry bank * 16 + the attribute's colour
  (bank: +14 bits 0-3), clear ones the background (+15); index 0 is
  transparent unless the layer has opaque colour 0 (X4).
- **Cursor.** At column +19, row +20 of the map, lines start to end of the
  cell (none if start > end). With +21 bit 6 it shows only in the shown
  phase.
- **Blink.** Per layer, +22 read at the start of each frame: when it
  changes to a non-zero P, the phase restarts as shown; then it flips every
  P frames. P = 0 stops it in its current phase. Shown after reset.
- **1-bit bitmap (11).** Eight pixels a byte, bit 7 the left one; set
  pixels are entry +14, clear ones +15 (index 0 transparent unless X4).
  Base and stride as for the other bitmaps; scroll and bits 0-2 ignored.

### 1.4 BASIC install by the host

Decided 2026-11-28: VIC-X BASIC is installed the way the TRX64 core's app
does it, by the host writing C64 RAM, not by the chip. The XRAM image, the
`$42` trigger at `$D06F`, CAP_FEAT bit 5 and STATUS2 bit 0 are dropped
from the spec (basic-extension.md section 11 is superseded), so the core
needs no install sequencer.

- **The image** (decided 2026-11-29). `basic/build/vxbasic.bin`: a load
  address, `$9800`, then 14,080 bytes up to `$CEFF`, the wedge as it sits
  in RAM. The back end is at `$9800`, `$A000-$BFFF` (RAM under the BASIC
  ROM) is zeros, and the front end is at `$C000`, starting with its 12-byte
  vector block. One file rather than two, so each host loads one file;
  writing zeros under the BASIC ROM right after a reset harms nothing.
- **What the host does.** Once BASIC's cold start has set its own vectors,
  it writes the image at its load address, then copies the 12 bytes at
  `$C000` to `$0300-$030B`. BASIC's top of memory has to drop to `$9800`
  too, but the wedge's tokeniser does that before the first typed line
  runs, so the host need not touch BASIC's pointers.
- **MiSTer** (C64X_MiSTer `c64.sv`). The OSD's main page has "VIC-X
  BASIC image" (a remembered file, so it loads again when the core
  starts; on the main page because an MGL can only load files there) and
  "VIC-X BASIC" Off/On. The core keeps the image in SDRAM at `0x100000`.
  With the option on, it installs after every reset and when the image
  loads, at the KERNAL's next `$FFCF` (READY waiting for input, the PRG
  loader's own point), through the PRG loader's I/O slots: a byte from
  SDRAM, then the byte into C64 RAM, the vector block last, about 28 ms.
  The HPS download waits during the copy, so "Reset & Run PRG" goes in
  after it.
- **VICE** (vice-vicx `src/vicx/vicx.c`). `-vicxbasic <file>`, resource
  `VICXBasicImage`. After every machine reset, as soon as all 12 bytes at
  `$0300` hold BASIC's stock vectors (the cold start has copied them; the
  RAM test is over), it writes the image into RAM and the vector block to
  `$0300`. Setting it installs at once. `tests/basic/b19` runs through it.
- **`SYS 64738`** is software: neither host sees it as a reset, and it
  restores the stock vectors, so the wedge is gone until the next reset.
- **Not a chip feature.** Nothing in the register map reports it. A
  program checks `PEEK(776)`/`PEEK(777)` (IGONE, `$0308`) for `$C0xx`.

### 1.5 DMA: the pixel blitter (X5)

Two new operation codes, with descriptor bytes +28 to +30 (unused today;
+24-+27 hold the scaled-copy steps).

The bytes are per operation. Since 2026-12-12 the scaled copy (operation
6) has its own +28 and +29, the start fractions taken from v1 (CAP_BLIT
bit 6, `hdl/scaled-start-fraction.md`): +28 the Y fraction and +29 the X
fraction, in 256ths of a source row and byte, read by operation 6 only.

| Op | Name | Meaning |
|----|------|---------|
| 7 | PIXCOPY | 2D copy with x in pixels: source and destination start at a pixel inside their first byte, length is the width in pixels, and each pixel is combined by the raster operation |
| 8 | PIXFILL | 2D fill of a pixel rectangle with the fill value, combined by the raster operation |

| Byte | Bits | Meaning |
|------|------|---------|
| +28 | 0-1 | Pixel depth: 0 1-bit, 1 2-bit, 2 4-bit, 3 8-bit |
| +28 | 2-3 | Raster operation: 0 copy, 1 OR, 2 AND, 3 XOR |
| +28 | 4 | Skip source pixels equal to the transparent value (+19) |
| +29 | 0-2 | Source: first pixel inside the first byte (0 = the leftmost) |
| +30 | 0-2 | Destination: first pixel inside the first byte |

CAP_BLIT bit 5 = PIXCOPY and PIXFILL. Both work in VRAM only.

**Pixel blitter details** (decided 2026-11-27, step 9):

- **Pixels in a byte.** At every depth the leftmost pixel is in the most
  significant bits, as the layers read them (1-bit: bit 7; 2-bit: bits
  7-6; 4-bit: the high nibble; 8-bit: the byte). A pixel value is its low
  1, 2, 4 or 8 bits; the fill (+18) and transparent (+19) values use only
  those bits.
- **Geometry.** +10-+11 is the width in pixels (0: nothing). With 2D,
  +12-+13 rows (0: nothing) and the signed strides +14-+17 in bytes, as for
  the other operations; without, one row. Pixel x of a row (0 to width - 1)
  reads source pixel +29 + x and writes destination pixel +30 + x, counted
  from the row's first byte. +29 and +30 keep only the bits the depth
  needs (0-7, 0-3, 0-1, none at 8-bit).
- **Each pixel.** v = the source pixel (PIXFILL: the fill value), then the
  raster operation with the destination pixel d: copy v, OR v | d, AND
  v & d, XOR v ^ d. The other pixels of the destination byte keep their
  values. PIXCOPY with +28 bit 4 leaves the destination pixel alone where
  the source pixel equals the transparent value (PIXFILL ignores the bit).
- **Order.** A pixel at a time, rows first to last and in each row left to
  right; each pixel's source is read just before its write, so an
  overlapping copy sees the pixels already written. Backwards (+1 bit 7)
  runs rows last to first and each row right to left; mirror (+1 bit 6)
  writes pixel x to destination pixel +30 + width - 1 - x. Both need CAP_BLIT
  bit 3, as for the other operations.
- **Spaces.** VRAM only: PIXCOPY needs source and destination space 1,
  PIXFILL destination space 1; any other space and the descriptor does
  nothing. Addresses wrap at VRAM's 128 KB (never the register space).
- **Reserved.** +28 bits 5-7 and the unused high bits of +29 and +30, write
  0. The descriptor now uses bytes 0-30; lists read entries 0-30.
- **Reporting.** CAP_FEAT2 bit 4 and CAP_BLIT bit 5, together.
- **Speed.** About a pixel a clock in the HDL (a byte read for each new
  source or destination byte); VICE counts one byte of busy time a pixel.

### 1.6 No badlines (X8)

Decided 2026-11-28: CTRL bit 5 hides the VIC-II's own graphics, and with
them hidden their badlines stop. There is no test of whether the layers
cover the screen.

- **Latching.** Bit 5 is latched with the rest of CTRL at the start of
  each raster line and holds for that line.
- **Badlines.** On a line with the bit latched there is no badline
  condition: no c-accesses, BA is not pulled low for them, and the CPU
  keeps those 40-43 cycles. RC is not reset and the VIC-II does not leave
  idle state, so VC and VCBASE stop advancing. Sprite DMA, the refresh
  cycles and the idle g-accesses are unchanged.
- **Graphics.** The VIC-II's character and bitmap pixels, foreground and
  background, in every mode (including idle state and the invalid modes),
  are drawn as the `$D021` background colour. They count as background
  everywhere: transparent with CTRL bit 4, behind VIC-II sprites whatever
  `$D01B` says, and they never set sprite-background collisions (`$D01F`).
- **Unchanged.** The border, VIC-II sprites and sprite-sprite collisions,
  the raster counter and raster IRQ, and every `$D011` bit (a DEN of 0 on
  line `$30` still means no badlines all frame).
- **Turning it off.** The VIC-II resumes from where it stopped, so a
  program clears the bit above line `$30` (or on a line it does not show)
  to get a normal text screen back from the next frame. Clearing it
  mid-frame shows whatever rows VC points at.
- **Reporting.** CAP_FEAT2 bit 7. In builds without X8, CTRL bit 5 reads 0
  and writing it does nothing.
- **Lock.** Like the other CTRL bits: it stays in effect while VIC-X is
  locked, and reset clears it.

## 2. Order of work

Each step lands in VICE first, with its conformance test, then in the HDL,
then on the MiSTer, where `tests/hw/run_mister.py` runs the same test. The
MiSTer build has to be checked for timing and fit at every step: it is at
83% of the logic and 431 of 553 RAM blocks at v1, 87% and 478 after step 4.

| Step | Contents | Why this order |
|------|----------|----------------|
| 1 | VERSION, CAP_FEAT bit 7, CAP_FEAT2 reading 0, STATUS2 reading 0; t04 updated | The base everything else reports through |
| 2 | X7 port offsets | Small, and VX80 and the Kawari front-end use it |
| 3 | X6 maths unit | Small, self-contained; 16x16 multiply uses DSPs |
| 4 | X4 opaque colour 0 | One bit, but the mixer needs "opaque 0" kept apart from "transparent" |
| 5 | Spikes for X1: how VICE can draw 640 pixels per line (the x64sc canvas holds one byte per lores pixel), and how the MiSTer core can run a 16 MHz pixel path through its scandoubler | X1-X3 are the biggest job; both platforms need a design before code |
| 6 | X1 hires layers, then X2 2-bit bitmaps, then X3 text layers | Needed by VX80 and by most Kawari software |
| 7 | X5 pixel blitter | Uses the depths from step 6 |
| 8 | X8 no-badlines bit | Changes CPU timing, so the widest regression run (stock-compat and all t-tests). Moved ahead of the BASIC install on 2026-11-28 |
| 9 | BASIC install by the host (section 1.4) | Needs VIC-X BASIC to exist; no chip change |
| 10 | Kawari front-end | Built on everything above (basic-extension.md section 12.4) |
| 11 | VX80, the 80-column editor (software, `vx80/`); Kawari's own 80-column driver, tests and demos on the MiSTer | Uses X1, X3, X4, X7 and X8; added 2026-12-02 |

## 3. Tests

New conformance tests in `tests/`, in the existing style (`; RUN:` and
`; PIXEL:` headers, run by `run-tests.py`, and on the MiSTer by
`tests/hw/run_mister.py`):

| Test | Checks |
|------|--------|
| `t36_caps2` | VERSION, CAP_FEAT bit 7, CAP_FEAT2, STATUS2, the remaining reserved registers |
| `t37_port_offset` | P0/P1 offsets: read and write at address + offset, address and offset unchanged, wrap at 18 bits, both ports independent |
| `t38_maths` | Multiply and divide, signed and unsigned, edge values ($0000, $FFFF, $8000), divide by zero, operands kept |
| `t39_opaque0` | A bitmap with colour 0 shows palette entry 0 with the bit set, the VIC-II background without it; tiles and 4-bit banks |
| `t40_hires` | Hires 4-bit bitmap (every hires pixel its own), with double width, 16x16 hires tiles scrolled by one pixel, the reserved 8-bit and 8x8-tile cases, hires colour 0 over a lores layer |
| `t41_bitmap2` | 2-bit bitmap, groups inside a bank, transparency |
| `t42_text` | Text layer: characters, attributes, the second set, cursor, blink timing, stride 80; the 1-bit bitmap mode (extended mode 11) |
| `t43_pixblit` | PIXCOPY/PIXFILL at every depth and starting pixel, each raster operation, transparency |
| `t44_nobadlines` | CTRL bit 5: cycle counts on a badline with the VIC-II graphics hidden; no effect while they show |
| `t45_fraction` | From v1 (`t36_fraction` there): the scaled copy's start fractions, +28 Y and +29 X (CAP_BLIT bit 6); PASS without checks on a build without bit 6 |
| `t46_dma_fault` | From v1 (`t37_dma_fault` there): the DMA fault bit (IRQ_STAT and IRQ_EN bit 3) and protected lists (DMA_CMD bit 3), CAP_BLIT bit 7; PASS without checks on a build without bit 7 |

The stock-compatibility suite (`tests/stock-compat.py`) runs at every step.

## 4. Open decisions

1. (Decided 2026-11-25: the register map in section 1, VERSION `$02`.)
2. (Decided, see 1.)
3. (Decided 2026-11-26: the attribute byte is Kawari's layout, so the
   Kawari front-end copies it unchanged. A per-cell background colour can
   come later as a mode of its own if wanted.)
4. (Decided 2026-11-26: yes, a 1-bit bitmap mode in extended mode 11, built
   with X3. It also gives the pixel blitter (X5) a 1-bit target.)

## 5. Progress

| Step | VICE (`vicx-v3`) | HDL (`v3`, `hdl/`) | MiSTer (`vicx-v3`) |
|------|------------------|--------------------|--------------------|
| 1 caps | done; t04 updated, t36 | done; tb_vicx_step1 updated, tb_vicx_v2 | `CAP_FEAT2 => x"60"`; built, t36-t38 pass on hardware |
| 2 X7 | done; t37 | done: each port has a second block copy for address + offset (only in builds with X7); tb_vicx_dma runs with offsets on | as above |
| 3 X6 | done; t38 | done: a `maths` process, one 17x17 DSP multiply and a 16-step divider | as above |
| 4 X4 | done; t39, t36 updated (CAP_FEAT2 $68) | done: `vicx_layer` latches mode bit 4 per line (HAS_OPQ); tb_vicx_step2/3 check it with and without X4 | `CAP_FEAT2 => x"68"`; fits (87% ALMs, 478/553 RAM blocks), timing met (worst setup slack 0.427 ns on HDMI; 3.005 ns on clk_sys, where VIC-X runs); t36 and t39 pass on hardware |
| 5 spikes | design in section 6: a double-width canvas while VIC-X is on | design in section 6: layers at 2x inside VIC-X | design in section 6: `ce_pix` at 2x all the time, `LINE_LENGTH` 1024 |
| 6 X1 | done; t40, t36 updated (CAP_FEAT2 $69); 768-wide canvas with VIC-X on, 1x2 double size; `run-tests.py` doubles PIXEL x, `HPIXEL:` for hires x | done: `vicx_layer` at half-pixel x, 128-word line buffer with X1; the video process takes each layer pixel at `pix_ce` and two clocks later; tb_vicx_step2/3 check both halves of every pixel | `ce_pix` 2x, `LINE_LENGTH` 1024, CAP_FEAT2 `$69`; fits (87% ALMs, 478 RAM blocks), timing met (0.502 ns HDMI, 0.886 ns clk64, 2.504 ns clk_sys); t36, t39, t40 pass on hardware, screenshots 764x270 |
| 7 X2 | done; t41, t36 updated (CAP_FEAT2 $6B), t40's band 7 now extended mode 10 | done: `vicx_layer` decodes a 2-bit block into four words (HAS_BMP2, gated on bitmaps); tb_vicx_step2 checks it with and without X2, with hires and opaque colour 0 | CAP_FEAT2 `$6B`; fits (87% ALMs, 478 RAM blocks), timing met (0.259 ns HDMI, 1.130 ns clk64, 2.702 ns clk_sys); t36, t40, t41 pass on hardware |
| 8 X3 | done; t42, t36 updated (CAP_FEAT2 $6F); t40's extended-mode band dropped (every extended mode is built in VICE now) | done: `vicx_layer` text cells through two block caches and a 4 KB font cache per layer, filled at frame start; 1-bit bitmaps eight words a block; blink per layer (HAS_TEXT, gated on layers); tb_vicx_step2 checks both with and without X3, with hires, opaque colour 0, the REU and DMA | CAP_FEAT2 `$6F`; fits (89% ALMs, 486 RAM blocks), timing met (0.051 ns HDMI, 0.982 ns clk64, 2.577 ns clk_sys); t36, t40, t42 pass on the MiSTer |
| 9 X5 | done; t43, t04 and t36 updated (CAP_FEAT2 $7F, CAP_BLIT $3F) | done: the DMA byte loop steps x in pixels for PIXCOPY/PIXFILL, a second 8-byte cache holds the destination block, descriptors and list entries load bytes 0-30 (HAS_PIX); tb_vicx_dma checks every depth and operation, overlap, mirror, backwards, the wrap, lists and a copy with a layer on, with and without X5 | CAP_FEAT2 `$7F`; fits (90% ALMs, 486 RAM blocks), timing met (0.079 ns HDMI, 0.883 ns clk64, 3.032 ns clk_sys); t43 passes on the MiSTer |
| 10 X8 | done; t44 new, t04 and t36 updated (CAP_FEAT2 $FF) | done: CTRL bit 5 latched per line and out to the VIC-II as `vic_nobadl` (HAS_NOBADL); tb_vicx_v2 checks the readback, the per-line latch, the lock and reset, with and without X8 | CAP_FEAT2 `$FF`; the VIC-II gates its badline and draws its graphics as `$D021` background; fits (90% ALMs, 486 RAM blocks), timing met with seed 1 (0.383 ns HDMI, 0.990 ns clk64, 3.713 ns clk_sys; seeds 7 and 8 miss HDMI in `ascal` by 0.1 ns); t44, t04, t36 pass on the MiSTer |
| 11 Kawari | done; k01-k07 new, t04 and t36 updated (CAP_FEAT $DF); `tests/run-kawari.py` runs Kawari's regtest, mathtest (2 expected failures from its own 16-bit constants), copyfill and dma, and checks pixels of its 80-column driver and four demos; the text swap bit added to X3 | done: the front-end in `vicx` (HAS_KAWARI, needs X7): decode, 256-byte overlay, one waiting operation, layer 0 set up on hires lines, `vic_hidegfx` split from `vic_nobadl`; tb_vicx_kawari follows k01-k07, the other testbenches run with it built but locked | CAP_FEAT `$5F`; `$D019/$D01A` bit 4 merged in the core, VIC-II `hidegfx` input; fits (92% ALMs, 487 RAM blocks), timing met (0.358 ns HDMI, 0.589 ns clk64, 2.445 ns clk_sys); k01-k07 pass on the MiSTer (k04 by its pixels), and t01, t03-t05, t07, t08, t29, t36-t44 still do |
| v1 port: scaled-copy start fractions | done in `vicx-v3` (c531e72f6); t45_fraction new (v1's t36_fraction), t04 allows bit 6 (CAP_BLIT $7F); the headless build the tests use predates it and skips t45 | done (73dc5ea): +28/+29 for operation 6 beside the pixel blitter's +28-+30, CAP_BLIT bit 6, descriptors read to +29 or +30; tb_vicx_dma with and without bit 6, with and without X5, and a must-fail run | built 2026-12-12 (f13b55d): `CAP_BLIT => x"5F"`, seed 2, timing met (+0.526 ns), 92% ALMs, 488 RAM blocks; a run of t04, t34, t35, t43 and t45 on the board is not noted |
| v1 port: DMA fault bit, protected lists, `port_rdy` and `dma_pend` (merge of `main`, 2026-12-21) | not yet: `vicx-v3` lacks the `dma-fault` branch and the review fixes of `vicx-turbo`; t46_dma_fault new (v1's t37_dma_fault) and passes with nothing checked, t04's check 22 now compares CAP_BLIT bit 5 with CAP_FEAT2 bit 4 (no CAP_BLIT bit is reserved); 69 of 70 runs pass on the headless build, u04's check 16 fails there as it does on any build before 2026-12-19 | done: CAP_BLIT bit 7 (HAS_FAULT) beside the pixel blitter, a protected list checked at the last descriptor byte the build reads (`DSC_LAST`); `port_rdy` stays two bits, each covering a port's copy at its address and the one at address + offset, so a turbo core holds reads of `$D05E`/`$D060` and of the Kawari front-end's VRAM data the same way; `dma_pend`; tb_vicx_dma with and without bit 7 and with X5, tb_vicx_v2 with `PWAIT` (a must-fail run without it); all 59 runs of `run_sim.sh` pass | not yet: `CAP_BLIT => x"5F"` in `vicx-v3`, it needs `x"DF"`; `port_rdy` and `dma_pend` are not wired (the fast CPU is on the v1 `turbo` branch) |
| VX80 | done (software): `vx80/`, b20-b22 in `tests/run-basic.py` (`# PRG: vx80`); VIC-X BASIC's `VTEXT 80`/`VTEXT 40` (token $EA, b23-b24); C= F1 and RUN/STOP-RESTORE entered at KEYLOG and $FE66 (b25); Kawari's 80-column driver showed lost fills on the MiSTer, fixed by holding the CPU and keeping IDX bytes written during an operation (section 8.5), in VICE too (it ends the running operation instead of holding) | the CPU hold (`kw_hold` into `cpu_halt`); tb_vicx_kawari checks three fills back to back; IDX bytes written during an operation kept at its end (`kw_iw`), checked too | CPU hold and IDX rule built with SEED 2 (92% ALMs, 488 RAM blocks; 0.443 ns HDMI, 0.754 ns clk64, 3.457 ns clk_sys); VX80's `tests/hw/vx80_check.s` passes; Kawari's regtest, mathtest, copyfill and dma pass, and its 80-column driver, ball, grogu, horse and split run (`tests/hw/run_kawari_mister.py`) |

Mirrored review of 6f31e26 (2026-11-25), fixed after it: views 2-3 left out
of builds without X7 (Yosys `nodma`: flip-flops back to v1's), CAP_FEAT2
reads only the bits built, one multiplier instead of two (one DSP fewer),
`vivado_xc7.sh` small builds without v3, t03 writes a still-reserved
register, comments on the divide-by-zero flag and on checking
`VICX_FEAT2_MATH` before waiting on busy, and tests for DMA writes into
the offset copies, undefined reads, a reserved code keeping the flag and
the maths state surviving a relock.

The stock-compatibility suite (`tests/stock-compat.py`) first ran after
step 6 (2026-11-26), with the VICE testprogs' VICII folder exported to
`../vice-testprogs` (next to this repo): 25 of 26 programs give the same exit code and
the same picture with VIC-X off and with VIC-X on but locked (the locked
run's 768-wide screenshot compared with every pixel pair halved).
`spritevssprite` fails (exit 255) the same way in both, so not through
VIC-X. Run again on 2026-12-05, after X8, the Kawari front-end and VX80:
the same 25 of 26, `spritevssprite` again failing the same way in both.

Timing figures before step 5 named the wrong clock: the 1.066 ns and
1.436 ns slacks were on `counter[1]`, clk64 (63.06 MHz, CLK_VIDEO and the
SDRAM), not on the VIC-X clock. VIC-X runs on `counter[2]`, clk_sys
(31.53 MHz), with 3.005 ns at step 4 (`C64.sta.summary`, `rtl/pll/pll_0002.v`).

## 6. X1 design (step 5 spikes)

Two read-only studies, 2026-11-26, checked against the code. Nothing is
built yet; each platform has a first experiment below.

### 6.1 VICE

Today: `vicx_mix_line()` mixes the layers into the VIC-II's line buffer
`dbuf` (`viciisc/vicii.c:440`), one byte per lores pixel, as slots of a
256-entry canvas palette (`translate_line`, `vicx.c`); `_draw_dummy`
copies it to the canvas (`viciisc/vicii-draw.c:85-95`), which is 384 wide
in PAL (`vicii_set_geometry`, `vicii.c:171`). The VIC-II renders 1X1 or
2X2 (`vicii-resources.c:190-195`). Screenshots are taken from the canvas,
so `-exitscreenshot` PNGs are 384x272 and the tests' PIXEL x is a canvas x.

Options:

| | How | For | Against |
|---|---|---|---|
| a | Canvas twice as wide while VIC-X is on: `dbuf` copied twice per pixel, or a 2x VIC-X line where a hires layer shows; aspect ratio halved; a new `PAL_NTSC_1X2` render mode for double size (the VDC in x128 does the same: wide canvas, aspect ratio, 1x2) | Real 640-pixel screenshots, so tests can check hires pixels; X2/X3 come free | Screenshots 768 wide: run-tests.py scales PIXEL x; the CRT (PAL) filter needs a 1x2 variant; lightpen mapping to check |
| b | Blend each hires pair into one lores pixel | Only vicx.c changes | Not 640 pixels: 80-column text unreadable; fails the spec |
| c | A side buffer that the 2x2 renderers read | Screenshots unchanged | Only with double size; generic render code learns about VIC-X; tests can't see hires pixels |

**Decided 2026-11-26: (a), 768 wide whenever VIC-X is enabled** (not only
while a hires layer is on, which would resize the window mid-session), so
stock x64sc is unchanged and VICE matches the MiSTer's constant 2x.

First experiment: in `vicii_set_geometry` double the canvas and screen
widths and the gfx x position and halve the aspect ratio; in `_draw_dummy`
write each byte twice; run with double size off (1X1). Expect a normal
picture, 768x272 screenshots, and every test passing with PIXEL x doubled
in run-tests.py. Then write alternating colours into one line's odd
pixels to show 640 across reaching the PNG.

### 6.2 MiSTer and the HDL

Today: the VIC-II's `enablePixel` fires every 4 clk_sys (7.88 MHz,
`fpga64_sid_iec.vhd:798-813`); VIC-X runs on clk_sys with `pix_ce` one
clock later and returns RGB one clock after that. C64.sv sets
`CLK_VIDEO = clk64` and makes `ce_pix` with a free-running divider, one
pulse in 8 clk64 (16 in the HQ2x-160 mode) (`C64.sv:1265-1287`), into
`video_mixer` (scandoubler or HQ2x), `video_freak` and ascal.

What the framework takes: `video_mixer` wants CLK_VIDEO at least 4x
`ce_pix`; 63.06 / 15.76 MHz is exactly 4, so 2x is the ceiling and is
allowed. The scandoubler measures the pixel period, the OSD its own line
length, and ascal takes up to 2048 pixels. `LINE_LENGTH` (default 768)
must go to 1024 for a doubled PAL line of about 808 (memory: the
buffers should stay the same number of M10K, to check in the fit).

Inside VIC-X the layer pipeline (`pbuf` read, `q_idx`/`q_ok`, `winner`,
palette RAM) is registered each clock, so it can already take a new pixel
every 2 clocks: run the layers' window x at 2x (`2 * x + half`), capture
`cur_*` at `pix_ce` and at `pix_ce + 2`, and leave the VIC-II and sprites
at lores. `pbuf` grows from 64 to 96 words (still 2 M10K); the palette
keeps one read port. VRAM: a 4-bit hires layer needs 8 bytes per C64
cycle, as an 8-bit lores layer does today, so two are fine; an 8-bit
hires layer would need 16, and two would use every VIC-X slot (late
pixels); with that and a full 640x200 8-bit screen taking 125 KB of VRAM,
8-bit hires is reserved (6.3).

Options:

| | How | For | Against |
|---|---|---|---|
| A | `ce_pix` at 2x all the time, every lores pixel sent twice; layers at 2x in VIC-X | One video mode, no re-lock; HDL change small (half-pixel strobe, wider pbuf) | Changes the video stream for all C64 output: HQ2x no longer smooths lores pixels horizontally, HQ2x-160 conflicts; integer-scale modes see 808 wide; analogue direct-video users see 808 samples |
| B | Two pixels per lores clock (two indices, two palette reads, serialised) | Lores timing untouched | More logic than A for nothing: the pipeline already runs at 2x |
| C | 2x only while a hires layer is on, switched at vsync (as HQ2x-160 is) | Stock output exactly as today | HDMI scaler, `video_freak` and analogue re-lock on every switch: a glitch |

**Decided 2026-11-26: A**, after a test core on the MiSTer (a "Pixel
rate test" OSD option: normal, always 2x, or switching every 128 frames;
it met timing with `LINE_LENGTH` 1024 and no extra RAM blocks). Hires layers: 1-, 2- and 4-bit only.

First experiment: in C64.sv only, `ce_pix` every 4 clk64 (locked to the
VIC-X pixel strobe rather than free-running) and `LINE_LENGTH(1024)`.
The picture should look the same; check HDMI, scanlines and HQ2x, the
VGA scandoubler, the OSD, integer scaling, the PAL/NTSC switch and the
wide crop. Then a VIC-X debug bit that outputs white on the second half
of each window pixel (1-hires-pixel stripes), and a tb_vicx_wide check
that `rgb_out` changes at `pix_ce + 2`. The clk64 domain has the least
slack in the core (1.436 ns), and the new `ce_pix` logic sits there.

### 6.3 Decisions

1. (Decided 2026-11-26: VICE canvas 768 wide whenever VIC-X is enabled, (a) in 6.1.)
2. (Decided 2026-11-26: MiSTer `ce_pix` at 2x for all output, A in 6.2.)
3. (Decided 2026-11-26: 8-bit hires reserved: no known user, the bandwidth
   limit, and 125 KB a screen. It can come later under its own capability
   bit, since hires with an 8-bit mode draws nothing until then.)
4. (Decided 2026-11-26, in step 6: hires 8x8 tiles reserved too.  A 4-bit
   8x8 tile row is 4 bytes but costs a whole 8-byte VRAM fetch, about 122
   fetches a line at 640 across.  GHDL with the SDRAM slot model: one hires
   8x8 tile layer alone keeps up, but not with the REU holding its slot
   (60,423 wrong pixels a frame) or next to a second layer (about 33,900);
   hires bitmaps and 16x16 tiles, even two layers with the REU, have none.)
5. (Decided 2026-11-26: VICE screenshots stay 768x272, the raw canvas; the
   double-size window doubles the lines only, a new `PAL_NTSC_1X2` render
   mode, 768x544.)
6. (Decided 2026-11-26: a layer in an extended mode (X2, X3) that the build
   does not have draws nothing, as the reserved hires cases do; X1 and X4
   bits are ignored instead, which leaves a valid v1 layer. Each v3 feature
   stays a build option, gated on what it needs (X1-X4 on layers, X5 on
   DMA), with `$D05C` reporting only what is built. Measured costs are in
   `hdl/README.md`.)

Found in step 6, older than v3: tb_vicx_step3 with the REU holding its
slot (`-gREU=true`, never in `run_sim.sh`) has late pixels in two lores
frames, 8-bit 8x8 tiles at an unaligned tile address (two VRAM blocks a
tile) beside a bitmap layer: about 66,000 wrong pixels a frame, with or
without X1.  A v1 limit, documented in `hdl/README.md` (keep tile data
8-byte aligned where the REU may run); not part of X1.

The text layer (X3) has the same small-fetch problem: a font byte per
character per line. It will need a font cache in the layer.

To check when step 6 starts: with `ce_pix` at 2x, MiSTer screenshots are
probably about 808 wide, so `tests/hw/run_mister.py` needs the same x
scaling as `run-tests.py`.

## 7. Size on the XC7A50T (2026-11-26)

From the area trial in a stripped TRX64 C64 (its notes are in the
TRX64-VIC-X repository, `docs/vicx/`, and cover v1 only): after synthesis
the `main` block is 10,234 LUT in that design and v3's is 10,722, so the
v3 features then in the tree (maths unit, port offsets, opaque colour 0)
cost about 490 LUT.  With the same cuts v1 at 64/16 sprites routed and v3
did not place: on the 50T the target is v1, and v3 is for the XC7A100T.
(Since 2026-12-22 the 50T has v2.0: the maths unit and no badlines fit
with both layers from the shared engine, `hdl/README.md`.)

## 8. Kawari front-end design (step 10)

Written 2026-11-30 from Kawari's `doc/REGISTERS.md` and from how its own
software uses the registers (`disks/`: the 80-column driver, Novaterm's
driver, the tests and demos), not from its HDL. Decided with the user on
2026-11-30: a text-layer bit for Kawari's case switch (8.6); sprite to
background collisions against hires pixels are not added (8.4); Kawari's
self-checking tests, 80-column driver and demos are built from the local
`vicii-kawari` repository and run as tests (8.8).

The front-end owns no pixels. Every Kawari register maps onto the VIC-X
engine: ports, port offsets, the maths unit, the palette, layer 0 and the
DMA engine with the pixel blitter.

### 8.1 Unlock, lock and decode

- **Unlock.** `86 73 67 50` ("VIC2") written to `$D03F`; a wrong byte
  restarts the sequence; other VIC-II writes leave it alone (Kawari
  software writes only `$D03F`). A write with bit 7 set relocks. Reset
  locks.
- **Exclusive.** While VIC-X is unlocked the Kawari sequence does
  nothing, and while Kawari is unlocked the VIC-X sequence at `$D06F`
  does nothing.
- **Decode.** `$D02F-$D03F` belong to the front-end only while it is
  unlocked; locked, they are stock (`$D02F-$D03E` read `$FF`, and `$D03F`
  is stock too apart from feeding the sequence). Not at the mirrors in
  `$D040-$D07F` or `$D100-$D3FF`.
- **Detection.** Kawari's utilities unlock, write `$D03F = 0` and expect
  to read 0 back. Unlocked, `$D03F` reads VIDEO_MEM_FLAGS as written,
  with bit 4 (persist busy) and bit 7 always 0.
- **Kawari mode.** The front-end's display state (8.4) and the palette
  mapping stay in effect after a relock, as on a real Kawari, until reset.
  A VIC-X unlock after a relock clears VIDEO_MODE1, so the VIC-X program
  starts from a stock screen.
- **Reporting.** CAP_FEAT bit 6 in builds with the front-end.

### 8.2 Registers while unlocked

| Register | Front-end |
|----------|-----------|
| `$D02F-$D032` | Write: maths operand 1 (high, low) and 2 (high, low), also kept as the blitter's parameters. Read: the result, highest byte first |
| `$D033` | Write: 0 unsigned multiply, 1 unsigned divide, 2 signed multiply, 3 signed divide (X6 codes 0, 2, 1, 3); others do nothing. Read: bit 0 divide by zero. Divide: remainder in `$D02F-$D030`, quotient in `$D031-$D032`. It is the X6 unit, so a Kawari operation changes MATH_A/B/R |
| `$D034` | Writes ignored (the "SPI" key, line states and bulk operations do nothing). Reads `$20`: flash locked (bit 3 clear), extensions allowed (bit 4 clear), saves locked (bit 5 set), never busy |
| `$D035/$D036` | IDX A/B: VIC-X port 0/1 offsets (X7). Also the DMA length (low, high) and the blitter's pointer (high, low) |
| `$D037/$D038` | VIDEO_MODE1/2, read back as written |
| `$D039-$D03B` | Port A: VIC-X port 0. Address bits 0-15 (bits 16-17 kept 0). A data access goes to address + IDX A, then steps the address by port A's function (1 +1, 2 -1, 0 none). Function 3: a write starts DMA (8.5); a read returns the data without a step |
| `$D03C-$D03E` | Port B: VIC-X port 1, the same with IDX B |
| `$D03F` | VIDEO_MEM_FLAGS: bits 0-1 port A function, 2-3 port B, 5 overlay, 6 persist (ignored), 7 relock |

- **Overlay.** With bit 5 set, both ports' data reach the 256-byte
  overlay file (8.3) at the address's low byte, instead of VRAM; IDX is
  not added there (REGISTERS.md: "RAM only"). Only the low byte, because
  Kawari's demos write the palette with the high byte still `$80` after a
  32 KB copy.
- Port addresses wrap at 64 KB.

### 8.3 Overlay file

| Bytes | Contents |
|-------|----------|
| `0x00-0x03` | "VIC2" after reset; writes kept |
| `0x1F` | The machine's chip: 1 (6569R3) on PAL, 0 (6567R8) on NTSC, 2 on 6567R56A; writes ignored |
| `0x40-0x7F` | Palette entries 0-15, 4 bytes each (R, G, B, spare), the VIC-X palette's own layout. A write stores `v & 63` scaled to 8 bits (`v << 2 \| v >> 4`); a read gives the entry's value `>> 2`; the spare byte reads back |
| `0x83/0x84` | VERSION 1.16: the oldest with overlay DMA and the DMA IRQ, which the tests and krps check for |
| `0x85/0x86` | Cursor: the VMEM address of the matrix cell (Novaterm), low byte first |
| `0x87/0x88` | CAP_LO `$8A` (DVI, configurable RGB palette, hires modes), CAP_HI 0 |
| `0x90-0x9F` | Variant name "VICX2", NUL-terminated, so `config` and `flash` see an unknown board ("Unrecognized board"). Kawari's `ascii_variant_to_board_int` (`disks/util/common/util.c`) takes any four-letter name as rev 3T, so it was "VICX" until 2026-12-05. `$D034` also keeps them out: writes do nothing, it reads flash locked, and no flash chip answers, so `flash` stops at "UNKNOWN FLASH" |
| the rest | Stored and read back (display flags, composite, timing), no effect |

### 8.4 Display

VIDEO_MODE1/2 are latched with the rest of the line's setup at the start
of each raster line, so mid-frame mode changes (the `split` demo) work
like VIC-X raster splits. With VIDEO_MODE1 bit 4 (hires) set, the line is
drawn by layer 0 with a setup the front-end makes; the VIC-X registers'
own layer 0 setup is not touched, only bypassed.

| Mode (bits 5-7) | Layer 0 |
|-----------------|---------|
| 000 80x25 text | Hires text (X1, X3), opaque 0. Matrix VIDEO_MODE2 bits 0-3 x 2 KB, attributes bits 4-7 x 2 KB, character set VIDEO_MODE1 bits 0-2 x 4 KB, stride 80, foreground bank 0, background `$D021`. Case: `$D018` bit 1 swaps the sets (8.6). Cursor at (cursor - matrix) mod 80 and / 80 when that is below 2000, else none; a block (lines 0-7) that blinks. Blink period 16 frames (Kawari: "every 32 frames", taken as the whole cycle) |
| 010 320x200x16 | 4-bit bitmap, opaque 0, base VIDEO_MODE2 bit 0 x 32 KB, stride 160, bank 0 |
| 011 640x200x4 | Hires 2-bit bitmap (X1, X2), opaque 0, base as 010, stride 160, group VIDEO_MODE2 bits 4-5 |
| 100 160x200x16 | 4-bit bitmap, double width, opaque 0, base VIDEO_MODE2 bits 0-1 x 16 KB, stride 80 |
| 001, 101-111 | Undocumented: no layer |

- **VIC-II graphics** are hidden on hires lines (drawn as `$D021`
  background, made transparent), with the VIC-II's border and sprites in
  front of layer 0. Badlines stop too, unless VIDEO_MODE1 bit 3 allows
  them. So the front-end needs "hide graphics" apart from "no badlines";
  X8's CTRL bit 5 sets both.
- **Not modelled:** `$D011/$D016` scroll in hires modes (undocumented);
  sprite to background collisions against hires pixels (decided
  2026-11-30: the hidden graphics never collide); the undocumented mode
  001 (640x200 with colour cells, used only by Kawari's visual `hires`
  test).
- **Palette.** From the first unlock until reset, VIC-II colours go
  through palette entries 0-15 (as CTRL bit 3), as on a Kawari, whose
  palette also colours the 40-column screen. Entries 0-15 start as the
  stock colours, so nothing changes until a program writes them.

### 8.5 DMA and blitter

A write to `$D03B` with both port functions 3 (`$D03F & 15 = 15`) runs one
operation through the DMA engine:

| Value | Operation |
|-------|-----------|
| 1, 2 | COPY in VRAM, port B's address to port A's, length IDX B:A; 2 backwards (+1 bit 7, from the last byte) |
| 4 | FILL at port A's address, length IDX B:A, value `$D03C` (port B's low address byte) |
| 8 | C64 RAM to VRAM: port B's address (bits 0-13, with CIA2's VIC bank as bits 14-15) to port A's |
| 16 | VRAM to C64 RAM: port B's address to port A's (bits 0-13 and the VIC bank) |
| 32 | Keep the blit source: width `$D02F-$D030`, height `$D031-$D032` (10 bits each), pointer `$D035:$D036`, x `$D039-$D03A`, y `$D03C`, stride `$D03D` |
| 64 | Blit: PIXCOPY at the depth of the current mode (4-bit for 010 and 100, 2-bit for 011, else nothing); destination pointer, x, y and stride as for 32; flags `$D02F`: bits 0-1 the raster operation, bit 3 transparency with the index in bits 4-7 (operation forced to copy) |

- **Overlay destination** (copy with VIDEO_MEM_FLAGS bit 5; port A's
  low byte): bytes `0x40-0x7F` go to the palette, scaled from 6 bits
  as above; bytes outside that range are skipped. krps depends on this.
- **Done.** The IDX registers keep their values while it runs and read 0
  when it ends (both, since 80col polls IDX A and the tests IDX B); a
  blit clears `$D03D` (port B's address high byte) when it ends.
- **IRQ.** The end of every Kawari operation sets `$D019` bit 4; with
  `$D01A` bit 4 set it raises the VIC-II IRQ (and `$D019` bit 7). Writing
  1 to `$D019` bit 4 clears it. Both bits exist only while Kawari is
  unlocked; locked they read as stock (1).
- **One waiting.** An operation started while the engine is still busy
  with the last one waits for it, with the registers as they were when
  `$D03B` was written; the IDX registers read 0 when the last one ends. A
  Kawari fills 80 bytes in 3 cycles, and the 80-column driver starts its
  second fill straight after the first without polling. One more started
  while one waits holds the CPU (on its next read, so the registers can't
  change) until the waiting one starts, then waits in its place (added
  2026-12-02: on the MiSTer, where DMA is slower while layers fetch, the
  driver's screen clear started a third fill while one waited, and it
  replaced the waiting one). VICE, which moves the data at once, ends the
  running one instead.
- **IDX written while it runs.** The end of an operation clears only the
  IDX bytes the CPU has not written since that operation started (added
  2026-12-02: the 80-column driver writes the next fill's length before a
  Kawari would have finished the last fill, so on the MiSTer the end
  wiped it and the next fill was empty).
- **Speed and the CPU.** The engine's own rate (VICE counts Kawari's 32
  bytes a cycle for fills). Transfers that touch C64
  RAM hold the CPU, as VIC-X DMA always does; a Kawari uses idle VIC-II
  cycles instead. Cycle-timed code such as krps sees different timing.
- **`$D030`** belongs to the maths unit while Kawari is unlocked (on the
  MiSTer, not to the core's turbo register).

### 8.6 Text layers: swapped character sets

A v3 addition to X3, decided 2026-11-30: in text mode, layer mode byte
bit 0 (ignored until now) swaps the two character sets: cells without
attribute bit 7 use tile base + 2 KB, and cells with it the tile base.
The Kawari front-end sets it from `$D018` bit 1, so Shift+C= switches
case in 80 columns as on a Kawari (the 80-column driver copies the whole
character ROM, upper case first).

### 8.7 Where it lives

- **VICE** (`src/vicx/vicx.c`): the decode in `vicx_d000_store/read`, the
  line setup in `vicx_start_of_line`, the operations built as descriptors
  for `dma_run`, `$D019/$D01A` bit 4 in `viciisc`.
- **HDL** (`hdl/vicx.vhd`, generic `HAS_KAWARI`): the decode and overlay
  file, a layer setup from the front-end muxed in at the line latch, a
  descriptor slot filled by the front-end, `vic_hidegfx` apart from
  `vic_nobadl`, and the `$D019/$D01A` bit 4 state for the core to merge.
- **MiSTer** (`c64.sv`, the VIC-II core): `$D019/$D01A` bit 4, the IRQ,
  `vic_hidegfx`, and `$D030` going to VIC-X while Kawari is unlocked.

### 8.8 Tests

- **Conformance** (`tests/k*.s`, run by `run-tests.py`): unlock, lock,
  exclusivity and decode; ports, IDX and the overlay; the maths layout;
  each mode's pixels and the case bit; each DMA operation, its done
  report and the IRQ; the blitter.
- **Kawari's own software**, built from `../vicii-kawari/disks` into
  `tests/build/` (never into that repository): the self-checking
  `regtest`, `mathtest`, `copyfill` and `dma` (they print `name:PASS`),
  the 80-column driver, and the `ball`, `hires` and `split` demos, with
  screenshots.

## 9. Open items from the v2.0 review (2026-12-22)

Found by the review of the v2.0 release and left for v3, because fixing
them changes the HDL the v2.0 builds were made and tested from:

- **A tile row across the end of VRAM.** In `S_ROW` of `vicx_layer.vhd`
  and `vicx_layers.vhd` the offset `o` is an `integer range -32 to 32`
  taken from a difference of two 17-bit addresses. When an unaligned row
  runs from `$1FFFF` on to `$00000` the difference is about -131,000: GHDL
  stops with a range error, and hardware takes the low bits. It is v1's
  code. `tb_vicx_layers` notes the seed that meets it. Compute the offset
  as a wrapped 17-bit difference, and add the case to a testbench.
- **The shared engine and the font load.** `vicx_layer` asks for a new
  block only when `f_gnt` is 0; `vicx_layers` looks at `waiting` and
  `req_r` alone. The block's grant is registered, so a request withdrawn
  at a `frame_start` that comes without `line_start`, during a font load
  (X3), can be granted on that edge and answered a clock later, when the
  engine has already asked again. Neither v2.0 build has X3, and after
  `line_start` the engine is two clocks from its next request, so v2.0 is
  not affected. Before a build has the shared engine with text layers:
  add `f_gnt(n) = '0'` to both conditions, and give a testbench a
  `frame_start` apart from `line_start`.
- **The Kawari tests k01 to k07 do not skip.** On hardware without the
  front-end they fail with code 2; they could end with SKIP as the
  CAP_FEAT2 tests do.
