# VIC-X v2: plan and register allocations

Draft 2, 2026-11-25. Register map approved 2026-11-25; steps 1-4 are in
VICE and the HDL (section 5). Branches: `v2` here (spec notes, tests, the HDL in
`hdl/`), `vicx-v2` in `vice-vicx` (the emulator) and `vicx-v2` in
`C64X_MiSTer` (the core's integration; the VIC-X HDL itself comes from
`../VIC-X/hdl`). All three start from the published v1.

v2 adds the optional features X1-X8 from
[basic-extension.md](basic-extension.md) section 12.3, the built-in BASIC
install from XRAM (section 11), and later the Kawari front-end
(section 12.4). Every addition has a capability bit, so v1 programs and
small builds are unaffected. The software parts (VIC-X BASIC, VX80, the
cartridge) are not hardware and are not in this plan.

The register map in section 1 was approved on 2026-11-25. Once programs
use these addresses, they are hard to change.

## 1. Register allocations (proposed)

### 1.1 Direct registers

Today `$D05C-$D06E` are reserved and read `$FF` (spec, "Direct registers";
`tests/t04_id_caps.s` checks this). v2 takes 15 of those 19 bytes.

| Address | Name | R/W | Meaning |
|---------|------|-----|---------|
| `$D05C` | CAP_FEAT2 | R | v2 feature bits: 0 hires layers (X1), 1 2-bit bitmap (X2), 2 text layer (X3), 3 opaque colour 0 (X4), 4 pixel blitter (X5), 5 maths unit (X6), 6 port offsets (X7), 7 no-badlines bit (X8) |
| `$D05D` | P0_OFS | R/W | Port 0 offset, 0-255 (X7) |
| `$D05E` | P0_ODATA | R/W | Read or write at port 0's address + P0_OFS. Neither the address nor the offset moves |
| `$D05F` | P1_OFS | R/W | Port 1 offset (X7) |
| `$D060` | P1_ODATA | R/W | As P0_ODATA, for port 1 |
| `$D061-$D062` | MATH_A | R/W | Operand A, 16 bits, low byte first (X6) |
| `$D063-$D064` | MATH_B | R/W | Operand B, 16 bits |
| `$D065` | MATH_OP | R/W | Write starts an operation: 0 unsigned multiply, 1 signed multiply, 2 unsigned divide, 3 signed divide. Read: bit 7 busy, bit 0 divide by zero |
| `$D066-$D069` | MATH_R | R | Multiply: the 32-bit product, low byte first. Divide: quotient (`$D066-67`), then remainder (`$D068-69`) |
| `$D06A` | STATUS2 | R | Bit 0: the last BASIC install succeeded (section 1.4). Other bits read 0 |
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
- A build without a v2 feature reads `$FF` at that feature's registers, as
  reserved registers do. CAP_FEAT2 and STATUS2 exist in every v2 build.

### 1.2 Existing registers, new bits

| Register | Bit | Meaning |
|----------|-----|---------|
| VERSION `$D042` | | `$02` for the v2 spec (major 0, minor 2, as v1 is `$01` for 0.1) |
| CAP_FEAT `$D047` | 5 | BASIC image present in XRAM (section 1.4) |
| CAP_FEAT `$D047` | 6 | Kawari front-end present |
| CAP_FEAT `$D047` | 7 | CAP_FEAT2 is valid. v1 builds read 0 here, so programs check this bit before reading `$D05C`, which reads `$FF` on v1 |
| CTRL `$D048` | 5 | No badlines (X8): honoured only while the VIC-II's own graphics are hidden behind the layers (section 3, X8) |
| UNLOCK `$D06F` | | Writing `$42` while unlocked: install VIC-X BASIC from XRAM (section 1.4). Every other value except `$00` and the key bytes is reserved |

### 1.3 Layer setup (32 bytes per layer)

Bytes +0 to +14 are used today. The mode byte's bit 4 is X4 (step 4); bits
5-7 are reserved and written as 0 (`VICX_LMODE_OPAQUE0` in `include/vicx.inc`).
v1 programs write bit 4 as 0 too, so they see no change.

| Byte | Bits | Meaning |
|------|------|---------|
| +0 | 4 | Opaque colour 0 (X4): colour 0 is drawn as palette entry 0 (or the bank's entry 0) instead of being transparent |
| +0 | 5-6 | Extended mode (X2, X3): 00 the mode in bits 0-1, as in v1; 01 2-bit bitmap; 10 text; 11 reserved |
| +0 | 7 | Hires (X1): 640 pixels across the 320-pixel window, two per lores pixel. With double width (bit 3) it cancels out to 320 |
| +14 | 4-5 | 2-bit bitmap: which group of four inside the palette bank (bits 0-3). Pixel value p is entry bank * 16 + group * 4 + p |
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

### 1.4 BASIC install from XRAM

As in basic-extension.md section 11, with these numbers:

- Trigger: `$42` to `$D06F` while unlocked.
- Image: the top 4 KB of XRAM. Header `VXB1`, 2-byte length, 2-byte sum,
  then the body for `$C000`, then the 12-byte vector block for
  `$0300-$030B`.
- Result: STATUS2 bit 0. CAP_FEAT bit 5 is the header check.

### 1.5 DMA: the pixel blitter (X5)

Two new operation codes, with descriptor bytes +28 to +30 (unused today;
+24-+27 hold the scaled-copy steps).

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

## 2. Order of work

Each step lands in VICE first, with its conformance test, then in the HDL,
then on the MiSTer, where `tests/hw/run_mister.py` runs the same test. The
MiSTer build has to be checked for timing and fit at every step: it is at
83% of the logic and 431 of 553 block RAMs today.

| Step | Contents | Why this order |
|------|----------|----------------|
| 1 | VERSION, CAP_FEAT bit 7, CAP_FEAT2 reading 0, STATUS2 reading 0; t04 updated | The base everything else reports through |
| 2 | X7 port offsets | Small, and VX80 and the Kawari front-end use it |
| 3 | X6 maths unit | Small, self-contained; 16x16 multiply uses DSPs |
| 4 | X4 opaque colour 0 | One bit, but the mixer needs "opaque 0" kept apart from "transparent" |
| 5 | Spikes for X1: how VICE can draw 640 pixels per line (the x64sc canvas holds one byte per lores pixel), and how the MiSTer core can run a 16 MHz pixel path through its scandoubler | X1-X3 are the biggest job; both platforms need a design before code |
| 6 | X1 hires layers, then X2 2-bit bitmaps, then X3 text layers | Needed by VX80 and by most Kawari software |
| 7 | X5 pixel blitter | Uses the depths from step 6 |
| 8 | BASIC install from XRAM | Needs VIC-X BASIC to exist; the hardware side can come earlier |
| 9 | X8 no-badlines bit | Changes CPU timing; last, with the widest regression run (stock-compat and all t-tests) |
| 10 | Kawari front-end | Built on everything above (basic-extension.md section 12.4) |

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
| `t40_hires` | 640-pixel bitmap: alignment, every second pixel, stride, with double width |
| `t41_bitmap2` | 2-bit bitmap, groups inside a bank, transparency |
| `t42_text` | Text layer: characters, attributes, the second set, cursor, blink timing, stride 80 |
| `t43_pixblit` | PIXCOPY/PIXFILL at every depth and starting pixel, each raster operation, transparency |
| `t44_nobadlines` | CTRL bit 5: cycle counts on a badline with the VIC-II graphics hidden; no effect while they show |

The stock-compatibility suite (`tests/stock-compat.py`) runs at every step.

## 4. Open decisions

1. (Decided 2026-11-25: the register map in section 1, VERSION `$02`.)
2. (Decided, see 1.)
3. The attribute byte copied from Kawari's layout (it makes the Kawari
   front-end a straight mapping), or a VIC-X layout of its own?
4. Should the 1-bit text layer also exist as a 1-bit bitmap mode? It costs
   little once the text layer exists. Extended mode 11 is free for it.

## 5. Progress

| Step | VICE (`vicx-v2`) | HDL (`v2`, `hdl/`) | MiSTer (`vicx-v2`) |
|------|------------------|--------------------|--------------------|
| 1 caps | done; t04 updated, t36 | done; tb_vicx_step1 updated, tb_vicx_v2 | `CAP_FEAT2 => x"60"`; built, t36-t38 pass on hardware |
| 2 X7 | done; t37 | done: each port has a second block copy for address + offset (only in builds with X7); tb_vicx_dma runs with offsets on | as above |
| 3 X6 | done; t38 | done: a `maths` process, one 17x17 DSP multiply and a 16-step divider | as above |
| 4 X4 | done; t39, t36 updated (CAP_FEAT2 $68) | done: `vicx_layer` latches mode bit 4 per line (HAS_OPQ); tb_vicx_step2/3 check it with and without X4 | `CAP_FEAT2 => x"68"`; fits (87% ALMs), timing met (VIC-X clock slack 1.436 ns); t36 and t39 pass on hardware |

Mirrored review of 6f31e26 (2026-11-25), fixed after it: views 2-3 left out
of builds without X7 (Yosys `nodma`: flip-flops back to v1's), CAP_FEAT2
reads only the bits built, one multiplier instead of two (one DSP fewer),
`vivado_xc7.sh` small builds without v2, t03 writes a still-reserved
register, comments on the divide-by-zero flag and on checking
`VICX_FEAT2_MATH` before waiting on busy, and tests for DMA writes into
the offset copies, undefined reads, a reserved code keeping the flag and
the maths state surviving a relock.

The stock-compatibility suite (`tests/stock-compat.py`) was not run for
steps 1-3: it needs the VICE testprogs, which are not on this machine. The
v2 registers decode only while unlocked, and t36 checks the locked mirror.
