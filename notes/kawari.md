# VIC-X and the VIC-II Kawari

Research note, 2026-11-23. Nothing was built or run. Kawari was cloned with
`--depth 1` to `../vicii-kawari` at commit `67aaab3` (2026-11-04).
Kawari paths below are relative to that checkout. VIC-X paths are relative
to this repo.

Tags used throughout:

- **[V]**: verified in Kawari source, docs or build reports, or in our own
  repos.
- **[I]**: inferred or estimated by me, not checked.

## Verdicts

**A. Could a VIC-X version run on a Kawari board? Only as a reduced "VIC-X
Lite", built as a Kawari fork. It cannot run VIC-X software unchanged.**

The FPGA has room for:

- the 256-colour palette;
- 64 KB of VRAM held inside the FPGA;
- one or two layers;
- the wide window;
- possibly a small sprite engine.

Three things rule out the rest. All three come from what a chip in the
VIC-II socket can see:

- The socket only gives the chip address lines A0–A5. Our registers at
  `$D040-$D06F` therefore land on stock registers `$D000-$D02F`, and the
  register map has to move into the 17 unused bytes `$D02F-$D03F`. Kawari
  itself uses those bytes.
- The chip cannot see the expansion port, the REU or any CPU address
  outside `$D000-$D3FF`. That rules out XRAM, the REU link and the CPU
  windows.
- Its DMA can reach only the current 16 KB VIC bank.

The Lite is worth doing only if real breadbin owners are a goal. It is
roughly 2–4 months of part-time work and needs a Kawari Large board to test
on. [I]

**B. Could VIC-X offer a Kawari compatibility mode? Yes, cleanly, as a
separate unlock (`"VIC2"` written to `$D03F`).** Its registers
(`$D02F-$D03F`) do not overlap VIC-X's (`$D040-$D06F`). Most of what
Kawari software uses maps onto hardware we already have:

- the VRAM ports;
- the 4-bit bitmap layer;
- the palette;
- DMA copy and fill.

The expensive parts are:

- the 640-pixel modes (80-column text and 640x200x4), which need twice the
  horizontal resolution;
- Kawari's pixel-granular blitter with raster operations (ROPs);
- per-line palette changes (*corrected 2026-11-25: already supported, see B.3*);
- turning off badlines.

Rough effort:

| Target | Without the 640-pixel modes | 640-pixel modes extra |
|--------|-----------------------------|-----------------------|
| VICE | 2–3 weeks | +2–3 weeks |
| MiSTer | 5–8 weeks | +3–5 weeks |

All of these are [I]. There is one register collision that needs gating:
`$D030`. It is Kawari's maths operand register, and the MiSTer core's
C128-style turbo register.

**Licence:** Kawari is **GPL-3.0-only** [V] (`LICENSE`, and the file
headers say "version 3", for example `hdl/rev_4H/top.v:5-7`).

- A compatibility mode written from Kawari's *documentation* copies no
  code, so it raises no licence issue.
- A Lite built on Kawari's HDL is GPL-3 as a whole. Our GPL-2.0-or-later
  code can be combined into it.
- Kawari Verilog must not be copied into VICE or the MiSTer core unless we
  accept GPL-3 for the combined work.

---

## A. VIC-X on the Kawari board

### A.1 Hardware facts

| Board | FPGA | Logic | RAM blocks | Multipliers | VRAM | Video out | Status |
|-------|------|-------|-----------|-------------|------|-----------|--------|
| Kawari Large, Trion (variant LG) | Efinix T20F256 (BGA256) | 19,728 LUT4, 13,920 FF | 204 × 5 Kbit | 36 | 64 KB, in-FPGA | DVI over micro-HDMI **or** analog RGB (one per firmware build), plus luma/chroma | current |
| Kawari Mini, Trion (variant LH) | Efinix T20Q144 | same die | same | same | 64 KB | luma/chroma only | current |
| Kawari POV (variant LJ) | Efinix T8 | not in repo | not in repo | not in repo | none | luma/chroma | no extensions, no new modes |
| Large, Spartan (variant LD, plus the beta with no suffix) | XC6SLX16-2FTG256C | 9,112 LUT6 [I, datasheet] | 32 × 18 Kbit = 576 Kbit [V hdl/README.md:45] | 32 DSP48A1 [I] | 32 KB in the old BRAM table; MODELS says 64K | DVI, RGB, luma/chroma | legacy: 10 beta boards plus 7 Rev C |

Sources for the table:

- The FPGA parts come from `doc/VARIANTS.md` [V].
- The T20 limits come from `boards/resource_usage_summary.py:19-25` [V].
- The features per board come from `doc/MODELS.md` [V].
- For the Spartan board, the 64K-versus-32K question is unresolved. See
  `hdl/README.md:19`: "Can, in theory, get 64k ... distributed ram".

Other board facts:

- **VRAM is block RAM inside the FPGA.** There is no external SRAM or
  SDRAM on any board [V]. `hdl/videoram_efinix.v:20-30` builds the 64 KB
  from eight 8 KB banks to work around an Efinity inference bug.
- Each board also has a W25Q16 SPI flash (2 MB, holding the bitstreams)
  and an M95160 EEPROM (2 KB, holding settings) [V `doc/VARIANTS.md`].
- **Shipped utilisation, firmware 1.19** [V]. These numbers come from the
  map and place reports in `disks/util/flash/hex/single/1.19/`.

  | Build | LUT4 | ADD | FF | Memory blocks | Multipliers |
  |-------|------|-----|----|---------------|-------------|
  | LG DVI (`LG_DVI-29MHZ-U.map.rpt:686-695`) | 8,242 | 314 | 3,440 | 133 DPRAM + 5 RAM = 138 / 204 | 5 |
  | LH, Mini (`LH.place.rpt:17-21`) | — | — | — | 134 / 204 (65.7%) | 5 / 36 |

  The LH build uses 9,411 of 19,728 logic elements (47.7%).

  64 KB of VRAM takes about 128 of the 204 blocks [I: 512 bytes per
  block].

- **Congestion.** "This design ended up being very congested and not all
  routing attempts will result in a good build. Need to sweep seeds" [V
  `boards/rev_4G/README.md:8`]. The author also writes: "my features take
  up practically all the fabric" [V `README.md:365`]. The logic is only at
  about 48%, so routing, not logic, is the real limit on Trion [I].
- **Clocks** [V `LG_DVI-29MHZ-U.timing.rpt:25-50`, PAL figures; NTSC
  figures in brackets]. The on-board oscillators supply 4× the colour
  clock: 17.734 MHz PAL (14.318 NTSC).

  | Clock | Frequency | Fmax in the shipped build |
  |-------|-----------|---------------------------|
  | dot4x, the main clock | 31.5 MHz (32.7) | 58 MHz |
  | col16x, for chroma | 71 MHz | 84 MHz |
  | DVI pixel | 29.6 MHz | — |
  | DVI 10× serialiser | 296 MHz | — |

  The main clock is 4 clocks per C64 pixel, the same arrangement as our
  `pix_ce` on the MiSTer ("four clocks apart or more",
  `hdl/vicx.vhd:31`).
- **Video modes** [V `README.md:26-29`, `56-118`]:
  - DVI is line-doubled at 2x/2y from one line buffer; there is no frame
    buffer (`README.md:254`). The default PAL build shows 782×576, which
    is about 391×288 C64 pixels, so most of the border is visible.
  - Analog RGB runs at 1x or 2x.
  - Luma/chroma comes from per-colour luma, phase and amplitude tables
    (16 entries each).

### A.2 What a chip in the VIC-II socket can see

| Question | Answer | Evidence |
|----------|--------|----------|
| Address lines | **Input on A0–A5 only.** A6–A11 (`adh`) are outputs only. Registers repeat every 64 bytes, so `$D040` is the same register as `$D000` and `$D06F` is `$D02F`. | [V] `hdl/rev_4H/top.v:65-69`; `hdl/registers.v:792` latches `adi[5:0]` |
| CPU writes outside its own registers? | No. The chip only knows its chip select (`ce`, the PLA's `$D000-$D3FF` I/O decode) and A0–A5. It sees the data bus but cannot tell which address a value belongs to. So it cannot snoop `$DF00` (the REU), `$D400` (the SID), and so on. | [V] `top.v:77`; [I] for the consequence |
| Bus master / DMA into C64 RAM? | **Yes, but only inside the 16 KB VIC bank.** CIA2 drives A14 and A15. Kawari drives the R/W line during VIC (phi1) cycles to write DRAM: `rw_ctl`, `registers.v:1705-1740`, `vicii.v:789-806`. Its DMA uses only idle phi1 cycles: 2–4 bytes per visible line, about 42 per border line, about 5 KB per PAL frame. | [V] `doc/REGISTERS.md:368`, `536-544`; `doc/FORKING.md:74` ("Write to memory from the VIC") |
| Can it stall the CPU? | It owns BA and AEC (`top.v:82-83`), as the real chip does for badlines and sprites. So in principle it can stop the CPU and take phi2 cycles too. Kawari does not do this. | [V] pins; [I] that cycle stealing works on real boards |
| DMA caveats | On the 250469 board the SuperPLA gates DRAM WE, so DMA writes need a jumper wire. VIC-phase reads of `$1000-$1FFF` in banks 0 and 2 return the character ROM, not RAM. | [V] `README.md:198`; [I] for the character-ROM case, which is standard C64 behaviour |
| REU-style link | **None.** There is no connection to the expansion port. The README lists the REU as merely "Untested but should work" when the motherboard clock is used (`README.md:393`). | [V] |
| IRQ | It drives the VIC IRQ pin, so VIC-X's IRQ can be ORed into it. | [V] `top.v:80` |
| Reset | The Large board sees reset only if a wire runs to the RST pad. The Mini cannot see reset at all. | [V] `doc/MODELS.md`, `README.md:419` |

### A.3 Which VIC-X features fit

VIC-X sizes come from `hdl/README.md:58-71`, measured on Artix-7 in LUT6.
The Trion counts in LUT4 assume **about 1.5–2× the LUT6 count** [I]: a
LUT4 holds a quarter of a LUT6's truth table, and VIC-X has wide
multiplexers.

| VIC-X feature | On Kawari | Why |
|---------------|-----------|-----|
| Unlock, ID, capabilities, CTRL, IRQ, FRAME | Fits, with a **different register map** | Only `$D02F-$D03F` can be decoded (A.4) |
| Two VRAM ports and the register space | Fits | About 1,600 LUT6 for the whole core, so about 2,400–3,200 LUT4 [I]. The register space (`$20000-$209FF`, 2.5 KB) is about 5 blocks |
| 256-colour palette | Fits on DVI and RGB, at 18 bits a colour | Kawari's RGB is 6 bits per channel (`REGISTERS.md:663`). The DVI line buffer must store 8-bit indices instead of 4-bit ones: about 4 more blocks, plus 1–2 for the palette [I] |
| 256 colours on composite | Needs new work | The chroma generator only has 16-entry luma, phase and amplitude tables. It would need 256-entry tables, filled by software, or RGB-to-YUV conversion. **This matters for the Mini, which only has composite** |
| 128 KB VRAM | **No** | 204 × 5 Kbit is about 127 KB raw, about 102 KB as bytes. **64 KB fits; 48 KB if sprites need more** |
| XRAM up to 16 MB, shared with the REU | **No** | No external RAM and no expansion-port link. The 2 MB flash is not usable as RAM |
| CPU windows (`$D054-$D059`) | **No** | The chip cannot decode CPU addresses outside `$D000-$D3FF` and cannot override RAM or ROM |
| Layer, tile or bitmap, 4/8-bit | One fits, two are borderline | About 1,830 LUT6 each, so 2,700–3,700 LUT4 [I]. About 7 blocks each for line buffers. A layer fetching from internal BRAM VRAM has ample bandwidth: about 2,000 clocks a line at 31.5 MHz |
| Sprites, 128 entries / 32 a line | **No** | 2,500 LUT6 plus 10 BRAM36 is too much |
| Sprites, 64/16 or smaller | Maybe, at 32/8 | 1,490 LUT6 plus 4 BRAM36 (about 29 blocks) for 64/16 [I] |
| DMA blitter | Partly: VRAM to VRAM; C64 RAM only inside the VIC bank | The full engine is 1,730 LUT6 and 4 DSPs. Without XRAM it is smaller [I] |
| Wide window | Fits | The DVI picture shows most of the border (A.1). VIC-X already tracks the 320×200 area from the VIC-II's flags |

**Budget** [I]. Kawari's own extensions would have to go: the hires
modes, blitter and maths unit. A VIC-II alone fits a T8, since POV builds
exist, so assume about 5,000–6,000 LUT4 for the VIC-II plus DVI and
chroma. To stay routable on Trion, keep total use at or under about 70%,
which is about 14,000 LUT4. That leaves **about 8,000–9,000 LUT4 for
VIC-X**: enough for the core plus one layer plus a small DMA, *or* the
core plus two layers. Sprites would need a cut-down engine.

### A.4 Register map problem and proposal

Our direct registers are `$D040-$D05B` plus the unlock at `$D06F`
(`include/vicx.inc:11-50`). On Kawari:

- Writes to `$D06F` arrive at `$D02F`, an unused register on a stock
  VIC-II, so **the unlock write itself is portable**.
- Everything else lands on live VIC-II registers. `$D040` becomes sprite
  0 X, `$D048` becomes sprite 4 X, and so on.
- Detection code that reads `$D040/$D041` for `$56 $58` fails safely: it
  reads sprite 0's X and Y.

Proposal: add a **compact register map**, also as an alias on the FPGA
targets so that one binary can run everywhere:

- Unlock and ID at `$D02F`.
- 13 live registers at `$D030-$D03C`:
  - CTRL, IRQ_EN, IRQ_STAT, FRAME (4);
  - port 0 address and data (4);
  - port 1 address and data (4);
  - DMA_CMD (1).
- VERSION, the CAP registers and CAP_BLIT move into the register space,
  read through a port.

This is a **spec decision for the user**. It also clashes with Kawari's
own map (B.3). On a Kawari fork the two unlocks would share `$D02F-$D03F`
as mutually exclusive modes.

**Rules for a Kawari fork** [V `doc/FORKING.md:11-28`]:

- Keep the `"VIC2"` activation, the `$D03B-$D03F` memory-port mechanism,
  VERSION (`0x83`) and the variant name (`0x90-0x9F`) working.
- Use our own 4-character branch name, for example `VICX` + `LG`.
- Release only multiboot images, never golden ones.
- Keep the SPI register (`$D034`) and the VMEM ports working, so that the
  upstream flash utility can still put stock firmware back. The fallback
  image covers mistakes, and the SPI lock jumper must be open to flash
  [V `README.md:429-437`, `REGISTERS.md:114-126`].

### A.5 Proposed "VIC-X Lite" for the Kawari Large (Trion)

**Keep:**

- the compact unlock and registers;
- the two ports;
- the register space;
- the 256-colour palette on DVI and RGB;
- 64 KB of VRAM in BRAM (`EXT_VRAM => false`, which our HDL already
  supports, `hdl/README.md` "VRAM inside or outside");
- layer 0 as tile or bitmap, 4/8-bit;
- layer 1 if it fits;
- the wide window;
- the frame IRQ;
- DMA copy and fill, VRAM to VRAM and to or from the C64 RAM of the VIC
  bank, using phi1 idle cycles plus optional BA cycle stealing.

**Report it honestly:**

- CAP_VRAM = 8 (64 KB);
- CAP_XRAM = 0;
- CAP_FEAT bits 3 and 4 limited;
- CAP_SPR = 0, or 32.

**Leave out:**

- XRAM;
- the CPU windows;
- 128 KB of VRAM;
- the full sprite engine;
- the blitter extras.

**The Mini** gets the same design, but composite needs the 256-entry
chroma tables.

**Porting risks** [I]:

- Our HDL is VHDL and Kawari's is Verilog. Efinity's mixed-language
  support and its VHDL RAM inference are unknown; Kawari already hit an
  Efinity bug with dual-port RAM inference.
- Timing at 31.5 MHz on a Trion C3 is probably fine. The Artix build closes
  at 77 MHz, and Kawari's main clock reaches 58 MHz in its own design.
- Kawari keeps its extensions on across soft resets
  (`registers.v:702`, the reset is commented out). VIC-X relocks on every
  reset, and the Mini cannot see reset at all.

---

## B. A Kawari compatibility mode in VIC-X

### B.1 Kawari's programming model

All of this is [V], from `doc/REGISTERS.md` unless noted. REGISTERS.md
numbers bits from 1 (Bit 1 is the LSB). **This note numbers them from 0**,
with the value in brackets where it helps.

**Unlock** (`REGISTERS.md:9-27`, `registers.v:1199-1225`):

- Write `86 73 67 50` ("VIC2") to `$D03F`.
- A wrong byte resets the sequence.
- It is refused if the extensions-lock jumper is open.
- Writing `$D03F` with bit 7 (value 128) set relocks.
- Detection by the utilities (`disks/util/common/util.c:9-17`): unlock,
  write 0 to `$D03F`, then read `$D03F == 0`. Then read the overlay magic
  bytes 0–3, which must be "VIC2" (`util.c:21-41`).

**Registers `$D02F-$D03F`, only while unlocked:**

| Register | Use |
|----------|-----|
| `$D02F-$D032` | maths operands and result |
| `$D033` | operator and flags |
| `$D034` | SPI register |
| `$D035/$D036` | port index (IDX) registers |
| `$D037/$D038` | VIDEO_MODE1 and VIDEO_MODE2 |
| `$D039-$D03B` | port A address and value |
| `$D03C-$D03E` | port B address and value |
| `$D03F` | VIDEO_MEM_FLAGS |

**VIDEO_MEM_FLAGS** (`$D03F`, `REGISTERS.md:132-141`):

| Bits (values) | Meaning |
|---------------|---------|
| 0-1 | port A function |
| 2-3 | port B function |
| 4 (16) | persist busy |
| 5 (32) | register overlay |
| 6 (64) | persist |
| 7 (128) | relock |

Each port function is one of: none, auto-increment, auto-decrement, DMA.

**Ports:**

- 16-bit addresses into 64 KB.
- An IDX register gives an indexed read or write without moving the
  address (`REGISTERS.md:316-340`).
- With the overlay bit set, port addresses `0x00-0xFF` reach the extra
  register file instead of RAM.

**Modes** (`VIDEO_MODE1`: bit 4 enables hires, bits 5-7 select the mode,
bit 3 allows badlines, bits 0-2 are the character base; `REGISTERS.md:143-250`):

| Value | Mode | Memory |
|-------|------|--------|
| 000 | 80×25 text, 16 colours | 4 KB character set, 2 KB matrix, 2 KB attributes |
| 010 | 320×200 bitmap, 16 colours | 32 KB, two pixels a byte |
| 011 | 640×200 bitmap, 4 colours | 32 KB, two bits a pixel, colour bank from COLOR_BASE |
| 100 | 160×200 bitmap, 16 colours | 16 KB |

- Text attributes: colour, blink, underline, reverse, alternate character
  set; a hardware cursor is at overlay `0x85/0x86`.
- Mode 001 exists in the HDL as "16k bitmap with color cells"
  (`hdl/hires_pixel_sequencer.v:143,157`) but is undocumented.
- The high nibble is the left pixel (`hires_pixel_sequencer.v:174-176`),
  the same as VIC-X (`vice-vicx vicx.c:1122`).
- Badlines can be switched off while a hires mode is on.
- Sprites stay low resolution. Sprite-to-background collisions treat
  "pixel == `$D021`" as background (`README.md:306`).

**Maths** (`REGISTERS.md:51-71`):

- Signed and unsigned 16×16 multiply, giving 32 bits.
- Signed and unsigned 16/16 divide, giving quotient and remainder, with a
  divide-by-zero flag.

**DMA** (`REGISTERS.md:342-544`), started by a write to `$D03B`:

| Value | Operation |
|-------|-----------|
| 1 | copy forwards |
| 2 | copy backwards |
| 4 | fill |
| 8 | DRAM to VMEM |
| 16 | VMEM to DRAM |
| 32 | blit, set source |
| 64 | blit, set destination and run |

- The transfer is done when the IDX registers read 0.
- DRAM addresses stay inside the CIA2 VIC bank.
- Firmware 1.16 and later can copy into the overlay registers (used for
  palette swaps), and adds a DMA IRQ: **bit 4 of `$D019`/`$D01A`**
  (`REGISTERS.md:370-379`).
- Speeds: 8 bytes a cycle for copies, 32 for fills.

**Blitter** (`REGISTERS.md:546-620`):

- Rectangles with x in pixels, so it shifts at sub-byte (nibble or 2-bit)
  granularity.
- Source and destination stride and base.
- ROPs: copy, OR, AND, XOR.
- An optional transparent colour index.
- Pixel depth follows the current mode.
- No clipping.
- About 4 pixels a cycle.

**Overlay registers**, port addresses `0x00-0xFF` (`REGISTERS.md:622-733`):

| Address | Contents |
|---------|----------|
| `0x00-0x03` | magic bytes |
| `0x04` | DISPLAY_FLAGS |
| `0x05` | EEPROM bank |
| `0x06` | DISPLAY_FLAGS2 |
| `0x07` | CFG_VERSION |
| `0x1F` | chip model |
| `0x40-0x7F` | **palette, 16 × RGBx, 6 bits per channel** |
| `0x80/0x81` | black level, burst amplitude |
| `0x83` | VERSION |
| `0x85/0x86` | cursor |
| `0x87/0x88` | CAP bits |
| `0x89` | timing change |
| `0x90-0x9F` | variant name |
| `0xA0-0xCF` | luma, phase, amplitude |
| `0xD0-0xD7` | VGA timing |

**Flash and configuration** (`REGISTERS.md:73-126`):

- `$D034` drives the SPI lines, or bulk 16 KB page reads and writes
  through VMEM, after the "SPI" sequence.
- The status bits report the SPI, extensions and persistence locks.
- Settings persist to the EEPROM when the persist flag is set.

### B.2 Software that uses it

All of this is [V] (`disks/README.md`, `disks/demo`, `disks/util`). The
built disks are on the GitHub releases page, which I did not download.

- **Demos:**
  - `ball` (colour cycling);
  - `hires/grogu` (320×200×16);
  - `hires/horse` (640×200×4);
  - `split` (a hires and lores raster split);
  - `racer80` (80-column BASIC);
  - `krps` (16 colours on every raster line: per-line palette loaded by
    DMA into the overlay registers, cycle-exact loop, PAL only, firmware
    1.16 or later);
  - `features`, the "Kawari Inside" demo (cc65 segments, blitter images,
    SID music, needs a real 1541 fast loader).
- **Utilities:**
  - `config` (config, rgbed, comped, eepromed, qs);
  - `80col-51200` (80-column BASIC editor, 2 KB at `$C800`, uses the
    copy/fill DMA to scroll);
  - `vmem-49152`;
  - `novaterm` (Novaterm 9.6c 80-column driver);
  - `ansii`;
  - `flash`;
  - `tests` (regtest, mathtest, blitter, copyfill, dma, hires, flashtest,
    rgbtest, lumatest).
- **Third party:** StrikeTerm with UP9600 ("Must load 80col.kawari first",
  `README.md`) [V]. Nothing else is listed. Ask the author (Questions).

80-column text, the main "useful" feature, accounts for most of the
practical software. It is the expensive mode.

### B.3 Mapping onto VIC-X

Labels in the "VIC-X today" column:

- **Have**: VIC-X hardware already covers it.
- **Small**: small new logic.
- **New**: new hardware.
- **Conflict**: clashes with how VIC-X works now.

| Kawari feature | VIC-X today | Work for compatibility |
|----------------|-------------|------------------------|
| `"VIC2"` unlock at `$D03F`, relock bit 7 | **Small.** Separate from `$D06F`. Lock on every reset, like VIC-X | Make the two unlocks mutually exclusive |
| Maths `$D02F-$D033` | **New, small**: multiplier plus a sequential divider | none |
| Ports A/B, inc/dec, IDX | **Have** (two ports, step codes). IDX is **Small** | Map onto VRAM `$00000-$0FFFF` |
| Overlay registers `0x00-0xFF` | **Small**: 256-byte file plus side effects | Magic "VIC2"; VERSION; a variant name such as "VICX"; CAP bits honest (no composite, timing or persistence) |
| Palette 16 × RGB at overlay `0x40` | **Have**: palette entries 0–15; CTRL bit 3 already maps VIC-II colours through them | Scale 6 bits to 8 bits |
| **Mid-frame palette changes (krps)** | **Have.** *Corrected 2026-11-25:* VIC-X palette writes take effect at once; `tests/t29_palette_split.s` checks it and passes on the MiSTer (`tests/build/mister_baseline_t77.txt:32`). `README.md:102` is an old progress note | none |
| 320×200×16 (mode 010) | **Have**: a 4-bit bitmap layer, stride 160, high nibble left | Colour 0 is transparent in VIC-X (`README.md:53,63`) but opaque black in Kawari: needs an "opaque 0" bit, or the layer drawn in front with the VIC-II showing palette colour 0. Kawari replaces the VIC-II graphics; VIC-II sprites stay in front |
| 160×200×16 (mode 100) | **Have**: 4-bit bitmap, double width, stride 80 | Same colour 0 issue |
| 640×200×4 (mode 011) | **New**: no 2-bit pixels and no 640-pixel resolution | Needs a double-rate pixel path |
| 80×25 text (mode 000) | **New**: 1-bit character set plus attribute layer at 640 pixels, blink, underline, reverse, cursor | Needs a double-rate pixel path |
| Hires window, xscroll/yscroll, raster splits (`split`) | Mostly **Have**: layer setup latched per line, raster splits work | Check how Kawari uses `$D011/$D016` scroll in hires modes |
| Badlines off in hires (VIDEO_MODE1 bit 3) | **New**, inside the VIC-II core | Changes CPU timing. Only when Kawari is unlocked |
| Sprite-to-background collisions against hires pixels | **Conflict**: VIC-X layers do not feed VIC-II collisions | Accept the difference, or add it |
| DMA copy/fill VMEM, DRAM↔VMEM in the VIC bank, done when IDX = 0 | **Have**: the DMA engine (copy, fill, C64 RAM) | Build a descriptor from Kawari's registers; OR in CIA2's bank bits; report done through IDX |
| DMA into overlay registers (palette swap) | **Small** | Route to the overlay file and the palette |
| DMA IRQ, `$D019`/`$D01A` bit 4 | **New**, small, inside the VIC-II core | Stock reads of those bits must not change while locked |
| Blitter: pixel-x rectangles, 4/2-bit, ROPs OR/AND/XOR, transparent index | **Partly have**: VIC-X has 2D masked copy with a transparent value, byte granular, no ROPs (`vicx.c:626-683`) | Add nibble and 2-bit shifting and the three ROPs |
| SPI and flash `$D034` | **Small** | Report the SPI lock as on (status bit 3, value 8); make bulk operations do nothing. Never touch the host's flash |
| Persistence and EEPROM | **Small** | Report persistence locked. VICE could persist to a resource; not needed |
| Chip model, NTSC/PAL (overlay `0x1F`), composite tables, VGA timing, lumacode | Store and read back, otherwise ignore | none |

**Register collisions:**

- **`$D02F-$D03F` against VIC-X: none.** VIC-X decodes `$D040-$D06F`
  (`vicx.c:912-939`). While locked, VIC-X treats `$D040-$D06F` as stock
  mirrors. Do not decode Kawari registers at their mirrors inside
  `$D040-$D07F`; real Kawari software is assumed not to use mirrors.
- **`$D06F`.** On real hardware it is the same register as Kawari's
  `$D02F`. On VIC-X machines the two are separate. Writing VIC-X's unlock
  sequence while Kawari is unlocked does nothing to Kawari, and the
  reverse also holds.
- **`$D030`.**
  - The MiSTer core's VIC-II implements a C128-style turbo register at
    `$D030` when turbo is on (`C64X_MiSTer rtl/video_vicII_656x.vhd:1710`,
    `1775`).
  - Kawari's maths operand uses the same address.
  - Kawari's own README reports a real-world clash: Super Mario Bros'
    turbo detection (`README.md:413`).
  - Rule: while Kawari is unlocked, `$D030` belongs to Kawari.
  - Whether the Ultimate has a similar register is unchecked. The TRX64U
    session may know.
- **`$D019`/`$D01A` bit 4:** only active while Kawari is unlocked.
- **Coexistence.** Keep the two modes mutually exclusive. Kawari VMEM
  would be VIC-X VRAM `$00000-$0FFFF`, and Kawari hires modes would be
  shown by a layer that the compatibility logic programs itself.

**Leaves stock VIC-II behaviour untouched?** Yes. Nothing changes until
the four-byte sequence is written to `$D03F`. The protection is the same
as on Kawari. One extra rule: relock on reset, which Kawari does not do.

### B.4 Effort estimates

All of these are [I].

**VICE** (`vice-vicx`, branch `vicx`; `vice/src/vicx/vicx.c` is 1,701
lines):

| Phase | Contents | Estimate |
|-------|----------|----------|
| 1 | Unlock, overlay, ports and IDX, maths, palette, modes 010 and 100 through the existing layer path, DMA copy/fill/DRAM translation, SPI and persistence stubs, `$D019` bit 4 | about 1,000–1,500 lines of C, 1–2 weeks |
| 2 | Blitter with ROPs and sub-byte pixels; per-line palette (already supported, see B.3); badline suppression in `vicii` (risky for timing) | 1 week |
| 3 | 80-column text and 640×200×4. The x64sc VIC-II canvas draws one byte per lores pixel, so 640 pixels needs a double-width draw buffer and changes to the video layer | 2–3 weeks |
| Tests | Conformance tests `kNN_*.s` in the style of `tests/`; stock-compatibility rerun | 3–5 days |

**MiSTer** (`C64X_MiSTer`, branch `vicx`). The build is already at **83%
of the logic and 431 of 553 block RAMs** (`hdl/README.md:178`), so space
is a constraint.

| Phase | Contents | Estimate |
|-------|----------|----------|
| 1 | Decode, overlay and register file, maths (DSPs), IDX, SPI stub, IRQ bit 4 in `video_vicII_656x.vhd`, `$D030` gating | 1–2 weeks |
| 1b | Hires modes 010/100 on a VIC-X layer: the compatibility logic writes the layer setup; colour 0 handling | about 1 week |
| 1c | DMA translation, including the VIC bank and SDRAM VRAM | about 1 week |
| 2 | Blitter with ROPs and sub-byte pixels, 1–2 weeks; per-line palette (already supported, see B.3); badline suppression plus regression, a few days | 2–3 weeks |
| 3 | The 640-pixel modes. Today `ce_pix` runs every 8 `clk64` clocks, 8 MHz (`c64.sv:1274-1282`); it would need a 16 MHz pixel path through the scandoubler/scaler, with every lores pixel doubled, plus a 1-bit text layer. Logic may not fit at 83% | 3–5 weeks |

Phases 1 and 2 add about 1,500–3,000 ALMs. Phase 3 adds more.

**Kawari Lite** (part A): 2–4 months part-time. It needs:

- a Kawari Large board, a breadbin C64 and Efinity;
- the VHDL port;
- the compact register map;
- an 8-bit DVI line buffer and a 256-entry palette;
- chroma tables;
- seed sweeps to get a routable build.

---

## Risks and open questions

1. **Spec change.** A Lite, or "one binary everywhere", needs the compact
   register map (A.4). Do we want that in the spec? It is the user's
   decision.
2. **Trion routability** at about 70% use, and Efinity VHDL support. Both
   are unknown until tried.
3. **Composite-only Mini.** 256 colours need 256-entry
   luma/phase/amplitude tables. Composite bandwidth also limits detail.
4. **Breadbin variance.** The 250469 needs a WE jumper for DMA writes,
   and SaRuMan SRAM boards have shown timing issues (`README.md`
   compatibility matrix). Any cycle stealing via BA is untested on real
   machines.
5. **Compatibility fidelity.** krps and `features` are cycle-timed. They
   depend on badline suppression and on how fast Kawari's DMA runs.
   VIC-X DMA on the MiSTer is slower for copies (about 5.2 MB/s against
   Kawari's 8 bytes a cycle, about 8 MB/s).
6. **640-pixel modes** are the most valuable compatibility feature
   (80-column BASIC, Novaterm, StrikeTerm) and also the most expensive,
   on both targets.
7. **Upstream VICE.** Whether upstream VICE or any other emulator already
   emulates Kawari is unchecked. The repo's `simulator/` is
   Verilator-style HDL simulation, not an emulator [I from the name; not
   read].
8. **Licence boundary.** Write the compatibility mode from the docs
   (`doc/REGISTERS.md`), not from `hdl/*.v`. A Lite fork is GPL-3 as a
   whole.
9. **`$D030` on the Ultimate.** Check whether the C64 Ultimate's turbo
   control uses `$D030` (for the TRX64U session).

## Questions for the Kawari author (Randy Rossi)

1. Is a fork named `VICX` with board codes LG/LH welcome? Do you want an
   "emulated Kawari" variant name or CAP bit, so that `config` and
   `flash` refuse to flash on VIC-X machines? Today
   `ascii_variant_to_board_int` returns BOARD_UNKNOWN for unknown names
   (`disks/util/common/util.c:135-152`).
2. Do the LG or LH boards have any unused FPGA pins brought out, for
   external PSRAM or SRAM, or a link to the expansion port?
3. What utilisation can the T20 route without seed sweeps? Did you try
   Efinity with mixed VHDL and Verilog? Is the dual-port RAM inference
   bug fixed in current Efinity?
4. Have you tried stealing phi2 cycles with BA/AEC for DMA? Are there
   interactions with the REU or SuperCPU when the VIC writes DRAM?
5. Which third-party software uses the extensions, beyond Novaterm and
   StrikeTerm? This would set the priorities for compatibility.
6. What is the status of the undocumented hires mode 001?
7. Is GPL-3.0-only deliberate, or would you allow "or later"? Would you
   relicense `kawari.inc` and the register docs permissively for
   emulators?
8. In hires modes, how do `$D011/$D016` scroll and the 38/40 column and
   24/25 row settings apply? And what is the exact sprite-to-background
   collision rule?
