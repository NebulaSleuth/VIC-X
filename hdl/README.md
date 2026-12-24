# HDL

The VIC-X block in plain VHDL with inferred block RAM and no vendor IP, so
the same files build in Quartus (MiSTer) and Vivado (Artix-7). It is
checked in GHDL against the same behaviour as the VICE fork.

| File | What |
|------|------|
| `vicx.vhd` | the block; its header describes the bus, video, memory and reset interface |
| `vicx_layer.vhd` | one tile or bitmap layer for one line at a time (two in the block) |
| `vicx_layers.vhd` | both layers from one fetch and decode engine, in place of the two `vicx_layer` when the block's `LAYER_SHARED` generic is set (see "The shared layer engine" below) |
| `vicx_sprites.vhd` | the sprite engine: selection, row fetch, line buffers, collisions |
| `tb/tb_vicx_step1.vhd` | step 1 testbench (follows conformance tests t01-t08, then a random stress of both ports) |
| `tb/tb_vicx_step2.vhd` | step 2 testbench: PAL lines of video, every pixel of each frame compared with the spec (t10-t14 cases, raster splits, port traffic; with `-gFLAT=true` the v2.1 frame latch) |
| `tb/tb_vicx_step3.vhd` | step 3: both layers in every mode, the order register, border pixels, splits |
| `tb/tb_vicx_step4.vhd` | step 4: sprites over two layers, the order with behind sprites, limits, collision list and IRQ after each frame |
| `tb/tb_vicx_layers.vhd` | the shared layer engine beside two `vicx_layer` on random lines, every displayed pixel compared |
| `tb/tb_vicx_wide.vhd` | the wide window: edges per line and per frame, border pixels as background, sprites and layers from the widened corner |
| `tb/tb_vicx_dma.vhd` | DMA engine testbench: each transfer also run on a reference that follows VICE's `dma_run`, memories compared; also the XRAM window decode |
| `tb/tb_vicx_v2.vhd` | the CAP_FEAT2 builds: capabilities, port offsets (v3, X7), the maths unit (v2, X6), CTRL bit 5 and `vic_nobadl` (v2, X8) |
| `tb/tb_vicx_kawari.vhd` | v3 (v3-plan step 10), the Kawari front-end (CAP_FEAT bit 6), after conformance tests k01-k07: the key and decode, ports, IDX and the overlay, the maths layout, bitmap and text lines captured off `rgb_out`, the palette mapping, `vic_hidegfx`, DMA with the queue and done report, the CPU held for a third start back to back, IDX written during an operation kept at its end, the IRQ bits, the blit; with `-gKW=false` the build without it |
| `run_sim.sh` | analyse, elaborate and run every testbench in `tb/`; steps 1 and 2 also with external VRAM; the Kawari testbench with and without the front-end, and the v3, DMA, step 2 and wide-window testbenches again with it built (`-gKW=true`); the DMA testbench also without the scaled copy's start fractions (`-gFRAC=false`, with and without the pixel blitter) and a must-fail run that expects them from such a build |
| `sdram-vram-plan.md` | VRAM in the MiSTer's SDRAM: design, bandwidth, status |
| `scaled-start-fraction.md` | spec change: start fractions for the scaled copy (CAP_BLIT bit 6, descriptor +28, +29) |
| `synth_xc7.sh` | Artix-7 (xc7) resource count for each block with GHDL + Yosys (see "On Artix-7" below) |
| `vivado_xc7.tcl` | the same in Vivado, placed and routed, with timing |
| `vivado_xc7.sh` | the usual Vivado builds, on both Artix-7 parts at 77 MHz |

    C:\msys64\usr\bin\bash.exe -lc "cd /d/Repos/VIC-X && sh hdl/run_sim.sh"

with `MSYSTEM=UCRT64` and `CHERE_INVOKING=1`; needs GHDL 6
(`mingw-w64-ucrt-x86_64-ghdl-llvm`). Prints PASS and exits 0, or lists each
failure and exits 1.

## VRAM inside or outside

With `EXT_VRAM => false` VRAM is block RAM inside the block. With
`EXT_VRAM => true` it is reached through the `vx_*` port, which on the
MiSTer is the VIC-X port of the C64X core's SDRAM controller
(`rtl/sdram_vicx.vhd` there, with its own GHDL testbench in `sim/`). Each
CPU port then keeps a copy of the 8-byte block it points at, fetched ahead;
writes are queued and update the copies. `run_sim.sh` runs the step 1
testbench with external VRAM at C64 speed (an access every 128 clocks,
read-modify-write cycles 32 apart) against a memory that answers after up
to 16 and up to 40 clocks. Deliberately breaking the write snoop or the
stale-fetch discard makes it fail, and so does a memory that takes up to
200 clocks (reads find no data ready: `vx_miss`). A core whose CPU can read
a data port again before the memory has answered (a turbo CPU: accesses a
C64 cycle apart) holds that read while the port's bit of `port_rdy` is
low; with the testbench's CPU doing so (`-gPWAIT=true`) the slow memory
and accesses 32 clocks apart pass, and without it they fail (`run_sim.sh`
checks that they fail on reads that found no data). The DMA engine's VRAM
writes share the write queue and leave four of its sixteen entries to the
CPU, whose port writes cannot wait: `tb_vicx_dma` writes through a port
during a fill of VRAM (before, 95 of 100 such writes were lost). The engine
also stops adding to the queue while a port waits for its block, whose
fetch goes only with the queue empty: `tb_vicx_dma` reads through a port
during a fill, held by `port_rdy` (40 clocks at most; before, until the
fill was over, 11,964 clocks).

## Putting the block into a core

Three things that are easy to get wrong, each met while wiring the block
into another C64 core:

- **The memory side must not forget a read at reset.** VIC-X still waits
  for a read that was in flight when `reset` came, and throws its data
  away. A memory adapter that is reset together with the block and drops
  the read leaves the `vx_*` port waiting for ever: every later port read
  gets $FF. The step 1 testbench resets the block at twelve distances
  from the start of a fetch; with `-gEXT=true -gDROP=true` its memory
  model forgets such a read and the run fails, as it must (`run_sim.sh`
  checks that it does).
- **A CPU faster than the memory has to wait for a data port.** With
  external VRAM a port's byte comes from a block fetched ahead, and a read
  made before the block is there gets $FF. A 6510 at 1 MHz never reads
  that soon; a turbo CPU does (seen on the C64 Ultimate: about one read in
  1,500 after a step of 32). The core holds a read of `$D04F` / `$D053`
  that the block claims (`claim`) while that port's bit of `port_rdy` is
  low, and strobes it when the bit is high. `port_rdy` is right from two
  clocks after an access that moved the port, so decide a cycle's read
  from it no sooner. A read the core cannot hold, such as the REU's cycle
  on a data port, can still miss.
- **`win_hit` and `win_addr` follow `bus_addr` with no register.** Use
  them only while `bus_addr` is the address of the access being made. In
  a core whose CPU steps some time after the bus was sampled, the old
  address is still there in between: a windowed read started then gets
  the last access's byte (seen as code that would not run from a window,
  while single reads worked). The decode into a core's memory map is also
  a long path; registering it by one clock is fine.

## On Artix-7

Built in Vivado 2026.2 (`sh hdl/vivado_xc7.sh`, which runs
`vivado_xc7.tcl`): the block alone, out of context, placed and routed at
77 MHz on speed grade -1, with VRAM outside (`EXT_VRAM`) as on the MiSTer.
Its ports are taken to come from and go to registers in the core around
it, with 2 ns of each clock for the wire. The XC7A50T in the Commodore 64
Ultimate has 32,600 LUTs, 65,200 flip-flops, 75 block RAM tiles and 120
DSP48; the XC7A100T that some Commodore 64s are built with has 63,400,
126,800, 135 and 240.

Measured 2026-12-19, with the start fractions, the DMA fault bit and
protected lists in the full builds (CAP_BLIT `$DF`; LUTs count LUT RAM
too; block RAM in 36 Kb tiles):

| Build | LUTs (of which RAM) | Flip-flops | Block RAM | DSP | XC7A50T | XC7A100T | Slack at 77 MHz |
|-------|---------------------|------------|-----------|-----|---------|----------|-----------------|
| Everything (the MiSTer build) | 9,435 (188) | 5,907 | 15 | 10 | 29% | 15% | +0.10 ns (50T), +0.01 ns (100T) |
| Everything, sprites 64/16 | 8,651 (274) | 4,709 | 9 | 10 | 27% | 14% | +0.17 ns |
| Layers and sprites 64/16, no DMA | 6,775 (250) | 3,817 | 8.5 | 6 | 21% | 11% | +0.38 ns |
| Layers only | 5,270 (84) | 2,191 | 4.5 | 6 | 16% | 8% | +0.65 ns |

The XC7A100T build came out of routing 0.006 ns short and met 77 MHz
after one more pass (`phys_opt_design`, then `route_design`, on its
`routed.dcp`); its slack above is the one after that pass. The figures of
2026-11-20, before those blitter additions (CAP_BLIT `$1F`), were 9,550,
8,531, 6,801 and 5,311 LUTs.

Each part's cost, from the differences between those builds:

| Part | LUTs | Flip-flops | Block RAM | DSP | Build option |
|------|------|------------|-----------|-----|--------------|
| Core: unlock, registers, register space, palette, the two CPU ports, VRAM port and write queue, colour remap, compositing | about 1,600 | 1,040 | 2.5 | 0 | always |
| Layer, each of two (tile and bitmap) | about 1,840 | 574 | 1 | 3 | CAP_FEAT bits 0, 1 |
| Sprite engine, 64 entries, 16 a line | 1,505 | 1,626 | 4 | 0 | CAP_FEAT bit 2, CAP_SPR, CAP_SPRLINE |
| Sprite engine, 128 entries, 32 a line: more than 64/16 | 784 | 1,198 | 6 | 0 | |
| DMA engine, XRAM windows and the blitter's operations | 1,876 | 892 | 0.5 | 4 | CAP_FEAT bits 3, 4, CAP_BLIT |

The CAP_FEAT2 features (v2: X6 and X8; v3: the other six), each measured by leaving it out of the full
build (`sh hdl/synth_xc7.sh NAME CAP_FEAT2=..`, Yosys, 2026-11-26; the
full build with `$69` is 14,028 LUTs with LUT RAM, 6,589 flip-flops, 8
RAMB36 and 1 RAMB18, 11 DSPs, and with `$00` 13,403 LUTs). Yosys moves a
few tens of LUTs between nearly equal builds, so small figures are rough:

| Feature | LUTs | Flip-flops | Block RAM | DSP | CAP_FEAT2 bit (needs) |
|------------|------|------------|-----------|-----|-----------------------|
| X1 hires layers | -292 | -122 | +2 RAMB36 | 0 | 0 (layers) |
| X2 2-bit bitmaps (decode, two layers) | 607 | 76 | 0 | 0 | 1 (bitmaps) |
| X3 text layers and 1-bit bitmaps (two layers, a font cache each) | 1,062 | 678 | +2 RAMB36 | 0 | 2 (layers) |
| X4 opaque colour 0 | 37 | 2 | 0 | 0 | 3 (layers) |
| X5 pixel blitter (PIXCOPY, PIXFILL) | 792 | 120 | 0 | 0 | 4 (the DMA engine) |
| X6 maths unit | 237 | 125 | 0 | 1 | 5 |
| X7 port offsets (a second block copy per port) | 425 | 174 | 0 | 0 | 6 |
| X8 no badlines (CTRL bit 5 out to the VIC-II) | about 0 | 1 | 0 | 0 | 7 (a VIC-II that takes `vic_nobadl`) |

X1 comes out smaller because each layer's line buffer grows from 64 to 128
words, which moves it from LUT RAM into a block RAM. X2 was measured
later, as the full build with `$6B` (14,663 LUTs, 6,665 flip-flops) less
the same with `$69` (14,056 LUTs: the X1-X7 rows above came from a
`$69` build of 14,028, inside Yosys's noise). X3 is `$6F` (15,737 LUTs,
7,347 flip-flops) less `$6B` measured again at the same time (14,675 LUTs,
6,669 flip-flops); its font cache is a 4 KB block RAM per layer, and the
eight more setup bytes per layer are 128 of its flip-flops. X5 is `$7F`
(16,879 LUTs, 7,467 flip-flops) less `$6F` measured again at the same time
(16,087 LUTs, 7,347 flip-flops; Yosys puts a few hundred LUTs more on the
same `$6F` design than it did at X3); 654 of its LUTs are in the `vicx`
block, the destination cache and the pixel step. X8 is `$FF` (16,869 LUTs,
7,468 flip-flops) less `$7F` measured at the same time (16,882 LUTs, 7,467
flip-flops): one CTRL bit, inside Yosys's noise. The rest of X8 is in the
host's VIC-II (a gate on its badline condition and on its graphics
pixels, `video_vicII_656x.vhd` in the MiSTer core), outside these counts. A layer in an extended mode (mode bits 5-6) that the build does not
have draws nothing.

### The shared layer engine

With `LAYER_SHARED` the block's two layers come from `vicx_layers.vhd`: one
copy of the fetch and decode logic, which works for one layer in a clock,
and for each layer its line's setup, its progress, its block caches, its
line buffer, font cache and display. The pixels are the same
(`tb/tb_vicx_layers.vhd`); a layer's line starts a clock or two later and
it waits out the other layer's step when both want the engine. Measured
in Vivado 2026.2 on the XC7A50T (2026-12-21), all six layer options on:

| Build | LUTs (of which RAM) | Flip-flops | Block RAM | DSP |
|-------|---------------------|------------|-----------|-----|
| one `vicx_layer` alone, after optimisation | 2,846 (0) | 901 | 2 RAMB36 | 4 |
| `vicx_layers` alone (both layers), after optimisation | 3,659 (308) | 1,192 | 4 RAMB36 | 3 |
| the block, sprites 64/16, CAP_FEAT `$1F`, CAP_FEAT2 `$FF`, routed | 12,195 (274) | 5,880 | 7 RAMB36, 8 RAMB18 | 13 |
| the same with `LAYER_SHARED`, routed | 10,346 (582) | 5,261 | 7 RAMB36, 8 RAMB18 | 8 |

Slack at 77 MHz out of context: -1.975 ns without (the DMA engine's
store), -1.275 ns with, where the worst path is now the engine's own: whose
turn it is, then the decode into a line-buffer word (0.18 ns to spare in
`vicx_layer`). For 77 MHz the turn would have to be worked out a clock
ahead; at the C64 Ultimate's 31.5 MHz it has some 10 ns. In the comparison
testbench with the MiSTer's memory slots the layers' fetch takes about 2 %
more clocks (the DMA engine waits for it), and no pixel is late on either
side; with the REU holding its slot and both layers in heavy modes both
sides have late pixels, the shared engine about a fifth more. GHDL's
synthesis takes the file. The MiSTer build has not been run with it.

In a whole machine: the Commodore 64 Ultimate's core 0.2.0 (VIC-X v2.0,
2026-12-22) has the shared engine with CAP_FEAT2 `$A0` and 128 sprites, 16
a line, beside both network interfaces, on the XC7A50T: 29,867 of 32,600
LUTs and all 75 block RAM tiles, worst setup slack +0.043 ns, met by the
eighth placement directive tried. The sprite table's live copy is in LUT
RAM there (`vicx_sprites.vhd`, `ram_style`), which costs about 200 LUTs
and saves four tiles. v2.0's MiSTer core and VICE have two engines.

The Kawari front-end (CAP_FEAT bit 6, v3 step 10; needs X7) measured the
same way, as the full build with CAP_FEAT `$5F` less `$1F` (Yosys,
2026-11-30): the `vicx` block grows from 6,637 to 7,769 LUTs and 328 to
376 LUT RAM (the 256-byte overlay file), 2,721 to 2,990 flip-flops, and 5
to 7 DSPs (the blit's two 8x8 row offsets); the layers and the sprite
engine move by Yosys's noise only (the whole build 16,612 to 18,125 LUTs
with LUT RAM). Most of it is the register decode and read mux, the
descriptor it builds for the DMA engine (with the operation waiting, 65
flip-flops, and the blit source, 68), and the layer 0 setup muxed in at
the line latch. The text layers' swapped-sets bit (mode bit 0) is a gate.

Vivado's own per-block report (`util_hier.txt`) moves logic across block
edges as it optimises, by several hundred LUTs between builds of the same
block, so the table takes whole-build differences instead. The full build
meets 77 MHz with little to spare; inside a whole C64 Ultimate
design, placed among the rest, it may need another stage or two (the
worst paths left are the sprite engine's draw step and the DMA's store,
`paths_reg.txt` lists them).

For 77 MHz (the first route came out at 57 MHz, with the CPU's and the
DMA's work for a clock chained into one 23-LUT path):

- The register copies (layer setups, order, wide window, DMA list
  address) follow a register-space store a clock later, so the store and
  the decoder behind them are no longer one path.
- Where the DMA's source and destination go (C64 RAM, VRAM, the register
  space, the palette, XRAM) is worked out when it moves to them, a clock
  before the byte step uses it.
- A DMA read from the palette waits out a clock in which the CPU accesses
  VIC-X (rather than taking the CPU's store as it happens), and the byte
  is used a clock after it is read.
- The frontmost layer or sprite pixel goes into a register before the
  palette RAM. A pixel lasts four clocks or more (four on the MiSTer, about
  ten at 77 MHz), so this costs no delay; `pix_ce` must now come no more
  often than every fourth clock.

`synth_xc7.sh` gives Yosys's count for each block (`synth_xilinx -family
xc7 -abc9`, Yosys 0.66, GHDL 6), with no placement or timing. Before the
timing work it counted 12,668 LUTs for everything, 10,936 with sprites
64/16, 9,323 with no DMA and 6,499 for the layers alone; Yosys maps less
tightly than Vivado, by about a quarter here.

The same full build measured 22,229 LUTs before this work (Yosys, same
flow); in Quartus (Cyclone V, the block alone) it went from 16,047 ALUTs
and 8,721 registers to 11,378 and 7,795. What changed, each checked with
`run_sim.sh`:

- DMA descriptors are read from the register space as each starts (28
  bytes, about 30 clocks), not kept in five copies in flip-flops; the
  next-descriptor byte is read when a descriptor ends.
- One register-space snoop for the CPU's, the DMA's and the sprites' stores
  (they take turns), not three.
- The VRAM write queue, the sprites' selection list and row buffers, and
  palette entries 0-15 are in LUT RAM. The palette's first-access copy of
  the stock palette takes 16 clocks instead of one; until an entry is
  copied it reads as stock (unless stored since), so it reads the same.
- The DMA's per-pixel `x * X step` is an accumulator, and a row's start is
  worked out over three clocks instead of two chained multiplies in one
  (for timing; about 150 ALUTs more, 2 DSPs fewer).
- The sprite row offset is a shift (the row length is a power of two).

Tried and taken back: shifts for the layers' map-width multiply, and a
narrower row gather in the layer, both cost LUTs (267 and 229 a layer)
where the DSP multiply and the original gather did not.

The blitter's operations are small (tens of LUTs each); switching them
off one at a time gives differences within the run-to-run noise.

The sprite engine's size is a build option (CAP_SPR 128 or 64 entries,
CAP_SPRLINE 32 or 16 a line; the capability registers report it). Almost
all of the difference is sprites a line (the selection lists, the collision
masks and the line buffers' mask bits are that wide); the table size is
mostly block RAM. With 64 entries the table's higher entries are ignored
(they are still stored in the register space). `run_sim.sh` runs the
sprite testbench at 64/16 too.

The table's live copy is eight memories of one byte per entry. They are
kept in LUT RAM (a `ram_style` attribute, which Vivado reads): past 64
entries Vivado gave each of them half a block RAM tile, eight half tiles
for a kilobit each. The sprite engine alone on the XC7A50T (Vivado 2026.2,
after optimisation, 2026-12-21):

| Entries / a line | LUTs (of which RAM) | Block RAM tiles | Tiles before |
|------------------|---------------------|-----------------|--------------|
| 64 / 16 | 1,539 (168) | 4 | 4 |
| 128 / 16 | 2,136 (254) | 5 | 9 |
| 128 / 32 | 2,812 (254) | 6 | 10 |

(Before, 128/16 was 1,845 LUTs and 128/32 2,609.)

The register space, the palette (`pal_r/g/b`) and each layer's line
buffer (`pbuf`) are written in the template GHDL's synthesis needs to infer
RAM (one write enable, an unconditional read). Written otherwise (writes
split by a case, two write enables with different data, a read replaced by
a constant past the end) GHDL builds them from about 35,000 flip-flops and
their read muxes, where Quartus still infers RAM; Quartus's result is the
same either way (checked 2026-11-19: the same 15 RAMs, 128,384 bits).

## Steps

1. Done: unlock, ID and capability registers, the two ports and VRAM, the
   register space, palette, VIC-II colour remapping, frame counter, IRQ.
2. Done: bitmap layers (CAP_FEAT bit 1). The core gives the block three
   more VIC-II flags per pixel: drawn from `$D021`, in the 320x200 window,
   border.
3. Done: tile layers, layer 1 and the layer order (CAP_FEAT bit 0). Each
   layer fetches its line from the line's own start, when its setup is
   latched (as the spec says), into a decoded line buffer the display reads
   behind the fetch; the window's left edge comes about 16 C64 cycles later.
4. Done: the sprite engine (CAP_FEAT bit 2, 128 entries, 32 a line, or as
   set by CAP_SPR and CAP_SPRLINE: 64 and 16 are also built and tested). The
   next line is prepared during the current one.
5. Done for the MiSTer (CAP_FEAT bits 3 and 4): the DMA engine reaches C64
   RAM, VRAM and XRAM through the SDRAM port, and holds the CPU through RDY
   while it touches C64 RAM; the XRAM windows make the core send a CPU (or
   REU) access to XRAM. Both need `EXT_VRAM`.

Blitter options (spec: optional per target, CAP_BLIT at `$D05B`): the
`CAP_BLIT` generic picks them. Done: expand and masked expand (bit 0),
remap (bit 1: the table is loaded into a 256-byte block RAM as the
descriptor starts), scaled copy (bit 2), mirror and backwards (bit 3);
strides are signed; lists in VRAM (bit 4: each entry fetched through the
read cache into a fifth descriptor slot); start fractions for the scaled
copy (bit 6, descriptor +28 and +29, see `scaled-start-fraction.md`;
the bytes are per operation, the pixel blitter's +28-+30 being its own);
the DMA fault bit (IRQ_STAT and IRQ_EN bit 3) and protected lists (DMA_CMD
bit 3), together bit 7, see `dma-fault-protected-lists.md`.
`tb_vicx_dma` checks them all against VICE's `dma_run` (the fractions
against its reference extended the same way; `run_sim.sh` also runs it
built without bit 6, and with a reference that expects fractions from a
build without them, which must fail).

Wide window: done. The block counts pixels from the line's start and
learns where the 320x200 area begins from the VIC-II, so the edges can move
out by up to 32 pixels each side, 35 lines up and 37 down (VICE's PAL
visible frame).

The sprite engine publishes the status byte (`$20841`) and the collision
list (`$20900`), and pulses the collision IRQ, at the start of the raster
line after the window's last line, once the last line's pairs are checked.
The block does not know how long the frame is, and its bottom edge stops at
37 lines whatever the frame: on an NTSC frame (263 lines) a bottom edge of
12 puts the window's last line on raster line 262, the frame's last, and
more than 12 puts it past the end. In both cases the line after never
comes, and the engine publishes at the start of line 0 of the next frame
instead (until 2026-11-30 it did not publish at all then, so nothing
collided). VICE stops the bottom edge at the last raster line and publishes
at the end of the window's last line, the same moment but for the clocks
the block takes to write the list. With the edge past the end the engine
has also prepared a line 263 that never shows; at line 0 it clears that
line out of its line buffer (384 clocks), or the pixels and collision masks
would show in the first or second window line of the next frame. `tb_vicx_wide -gLINES=263` checks the list with the window
ending on the last line and past it.

The engine prepares a line while the one before it shows, and the left and
right edges are latched per line, so a line's width is not known when it is
drawn. It is drawn to the widest window (384 pixels) and shown with its own
line's width; the pixels past that width are cleared as the line starts
(up to 64 clocks), since the display clears only what it shows. Until
2026-12-01 a line was drawn with the width of the line before: pulling the
right edge in left sprite pixels in the buffer that showed when the edge
went out again, and letting it out showed one line cut at the old width.

On the MiSTer (2026-11-15/16, CAP_FEAT $1F, 83% of the logic, 431 of 553
block RAMs, timing met): t01-t28 as far as they run on hardware pass (t04
only differs in CAP_XRAM, which is 16 with the REU on), and all six demos
run: sixteen, gallery, parallax, bullets, bigworld and wide
(`tests/hw/run_demo.py`).

Known limits on the MiSTer, all from SDRAM bandwidth (one 8-byte block per
free slot, 4 slots a C64 cycle, 3 while the REU's DMA runs):

- While REU DMA runs, two 8x8 8-bit tile layers, or the heaviest sprite
  line (640 8-bit pixels) over two layers, can miss pixels (drawn
  transparent, `lay_late`). Without REU DMA they fit.
- Tile data at an address that is not a multiple of 8 costs two blocks
  per tile row instead of one: while REU DMA runs, 8x8 8-bit tiles at an
  unaligned tile base beside a bitmap layer miss pixels (about 66,000 a
  frame in `tb_vicx_step3 -gEXT=true -gREU=true`). Keep tile data 8-byte
  aligned where the REU may run.
- Hires layers (v3, X1) are 4-bit bitmaps and 4-bit 16x16 tiles, which fit
  even two at once with REU DMA running. 8x8 hires tiles would need a block
  per tile, about 122 a line, and are reserved for that reason.
- The DMA engine waits while a layer or the sprite engine fetches its
  line, so it cannot make them late; it runs in the rest of each line
  and in the border. Measured (`tests/hw/dma_bench.s`, 2026-11-17, before
  that change): 64,000 bytes XRAM to VRAM in 191 raster lines (about
  5.2 MB/s), a fill in 127 lines (7.9 MB/s), 217 lines with an 8-bit
  bitmap layer on; with the wait, 229 lines with the layer on (a fill
  148) and the same as before with it off; since VIC-X reads take a
  clock more (the two-stage pin capture, 2026-11-18), 253 lines with the
  layer on (a fill 164). Copies are under the spec's 8 MB/s target: each 8
  bytes take one read slot and four one-word write slots.
- Collisions are checked one pair a clock as each line shows. A heap of
  sprites with hundreds of pairs at a pixel falls behind, so the list can
  hold other pairs than VICE's; the count (127) and the full flag agree.
- Without XRAM (REU off) the windows take no accesses, where VICE reads
  `$FF` there.
- Turbo: VIC-X's slots are the turbo CPU slots; with turbo on, VIC-X gets
  only what turbo leaves.

The MiSTer core it goes into is the `vicx` branch of `D:\Repos\C64X_MiSTer`
(the MiSTer C64 core; drive 9 was removed while VRAM was block RAM, and is
back since VRAM moved to SDRAM). Its 1541 reads D64 tracks that the
MiSTer's main program places in DDR3, so it needs a Main_MiSTer from May
2026 or later; with an older one `.d64` images show no files (`.d81` work).
