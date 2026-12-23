# VIC-X BASIC, the 80-column editor, Kawari compatibility and the cartridge: design draft

Draft 5, 2026-11-29. Sections 1-10 are built: VIC-X BASIC is
`basic/vxbasic.s` ([basic/README.md](../basic/README.md)), with its tests in
`tests/basic/`. The rest is not built yet. Sections 1-10 fix the BASIC
extension's command set, syntax and hooks into BASIC V2. Section 11 adds a
built-in install from XRAM. Section 12 makes Kawari compatibility a thin
front-end on the one VIC-X engine, with eight optional VIC-X additions.
Section 13 is the 80-column editor, which is software. Section 14 is the
VIC-X cartridge: phase 1 carries VIC-X BASIC, the editor and a fast loader.
Section 15 collects the open decisions, which are marked **[decide]** in
the text.

## 1. Goals

- Make every example in the spec's "Using VIC-X from BASIC" section a few
  lines long, without POKE arithmetic or the port-write subroutine.
- Hide the two traps BASIC programmers hit today:
  - the unlock sequence has to be written with nothing in between;
  - POKE to a data port steps twice. ROM POKE stores through `STA ($14),Y`,
    which reads before it writes. The wedge uses `STA abs`, so ports step
    exactly once.
- Anything BASIC is too slow to do byte by byte is handed to the blitter.
  `VCLS`, `BOX ...,1` and `BLIT` start a DMA job and return, so BASIC gets
  assembly speed for fills and copies.
- Change nothing for stock software. VIC-X BASIC is an ordinary program you
  load. Without it, BASIC and the hardware behave exactly as before.

What it is not: a full graphics BASIC (no turtle graphics, no music, no
structured programming). Those can come later on the same token range.

## 2. Packaging and memory

| Item | Choice |
|------|--------|
| File | `VXBASIC.PRG`, built from `basic/vxbasic.s` with ca65/ld65, like the demos |
| Load | Three routes, all opt-in: the `.prg` (below), a cartridge image, and an install by the host (v3-plan.md section 1.4; it replaces the XRAM install of section 11). `.prg`: `LOAD"VXBASIC",8` then `RUN`. A BASIC stub at $0801 copies the two parts into place, sets the vectors, lowers BASIC's top of memory, prints a banner, then runs `NEW`. Running it again just installs it again. |
| Code | Two parts, 5.8 KB in all (section 9). The front end at $C000-$CEFF (3.75 KB): vectors, tokeniser, `LIST`, dispatch, argument parsing, the setup, palette, layer, sprite, memory and blitter commands, and the functions. The back end at $9800-$9FFF (2 KB): `VCLS`, `PLOT`, `LINE`, `BOX`, `SPRITE`, `VX`, the `VMODE` tables and the variables. |
| Buffer | $CF00-$CFFF: the 256-byte `VLOAD` buffer and scratch for `XPOKE`/`XPEEK`. |
| Zero page | $FB-$FE (free under BASIC), plus BASIC's own temporaries during a statement. |
| VIC-X port | **Port 1** only. The wedge sets the port-1 address at the start of every command. Port 0 stays free for the user's own POKEs and for IRQ code. |
| DMA | **Descriptor 3** only. Descriptors 0-2 stay free for the user. Every wedge DMA waits until the blitter is idle before it starts, and again before the statement returns. |
| BASIC memory | $0801-$97FF. The installer sets BASIC's top of memory (MEMSIZ `$37/$38`, and the KERNAL's `$0283/$0284`) to $9800, so `FRE(0)` is 36863 instead of 38911. After a host install the tokeniser does it, before the first typed line runs, whenever the top is above $98FF. |

**Decided 2026-11-29: $C000 plus 2 KB below $A000.** The full command set
came to 5.8 KB, more than $C000-$CEFF holds. Of the two ways to find the
room, lowering BASIC's top by 2 KB was chosen over running a back end in
the RAM under the BASIC ROM: it costs 2 KB of `FRE(0)`, but no bank switch,
and it does not clash with programs that keep a bitmap, charset or data at
$A000-$BFFF (common in VIC bank 2), which would fail silently.

Other packaging:

- **Cartridge**: the VIC-X cartridge (`VICX.CRT`, Magic Desk type, section 14)
  installs VIC-X BASIC at power-on, with VX80 and a fast loader, then
  switches its ROM off, so BASIC keeps its RAM.
- **Built-in install from XRAM**: the core holds the image in XRAM and
  copies it in on request. See section 11.

Rejected: replacing the BASIC ROM in the core. That would make the core
differ from a stock C64 at power-on.

## 3. Hooking BASIC

All hooks go through the RAM vectors at $0300-$030B, the way Simons' BASIC
and most wedges work.

| Vector | ROM default | Wedge use |
|--------|-------------|-----------|
| $0300 IERROR | $E38B | Error messages 30-31 (`VIC-X NOT FOUND`, `VIC-X LOCKED`); all others go to ROM. |
| $0304 ICRNCH | $A57C | Tokeniser: our keyword table first, then the ROM table. It must keep the ROM rules: nothing is crunched inside quotes or after `REM`/`DATA`. |
| $0306 IQPLOP | $A71A | `LIST`: tokens $CC-$E9 print our keywords (outside quotes); everything else goes to ROM. |
| $0308 IGONE | $A7E4 | Statement dispatch: tokens $CC-$E4 run our handlers; everything else goes to ROM. |
| $030A IEVAL | $AE86 | Function dispatch (tokens $E5-$E9), plus hex constants (`$1F40`, see section 6). |

ROM entry points used, checked against the ROM (901226-01):
`CHRGET $0073`, `CHRGOT $0079`, `FRMNUM $AD8A`, `FRMEVL $AD9E`,
`CHKCOM $AEFD`, `PARCHK $AEF1`, `QINT $BC9B`, `SNERR $AF08`,
`FCERR $B248`, `ERROR $A437`, `NEWSTT $A7AE`. Two re-entry points matter:
`IGONE` hands ROM tokens to `$A7E7` (after GONE's own `CHRGET`), and
`IEVAL` hands everything that is not ours to `$AE8D`, after EVAL's own
`CHRGET` at `$AE8A` (entering at `$AE8A` skips the operand's first
character).

**Values above 65535.** Port and XRAM addresses go up to $3FFFF and
$FFFFFF, beyond `GETADR`. The wedge evaluates with `FRMNUM`, then converts
the float with `QINT` into a 32-bit integer and range-checks it. Negative
numbers and out-of-range values give `ILLEGAL QUANTITY`.

**RUN/STOP-RESTORE.** The BASIC warm start does not reset $0300-$030B, so
the wedge stays installed. VIC-X itself stays unlocked and keeps showing its
layers.
**Deferred (2026-11-29):** RUN/STOP-RESTORE does not run `VXOFF`. It needs
an NMI hook (about 40 bytes), and both parts of the wedge are full. Type
`VXOFF` instead.

## 4. Presence and safety

- `VXON` does the unlock with interrupts off (`SEI`, three `STA $D06F`,
  `CLI`). It then checks both ID bytes ($D040 = 86, $D041 = 88), sets a
  wedge flag and returns. If the IDs are wrong it writes 0 to $D06F, so the
  write lands on an unused VIC-II address on a stock machine, and stops with
  `VIC-X NOT FOUND`.
- Every other command checks the wedge flag and the ID bytes before it
  touches $D040-$D06F. While VIC-X is locked those addresses mirror the
  VIC-II registers, so a write would change sprite positions or colours.
  If either check fails: `VIC-X LOCKED`.
  The ID check matters because a program may POKE 53359,0 behind the
  wedge's back. It costs two reads.
- The wedge never writes $D000-$D03F itself. The VIC-II stays the user's,
  through ordinary POKEs.

## 5. Commands

Notation: `[ ]` is optional. All arguments are expressions.
Space codes: **0 = C64 RAM, 1 = VRAM / register space, 2 = XRAM**. These
are the descriptor's own codes.

### Setup

| Statement | Effect |
|-----------|--------|
| `VXON` | Unlock and check, as in section 4. |
| `VXOFF` | CTRL = 0, then relock. The C64 is a plain C64 again. |
| `VMODE m [,layer[,base]]` | Picks a preset screen (below). Sets up the layer, switches it on in CTRL together with CTRL bit 16 (VIC-II background transparent, so the layer shows behind the text), sets the "drawing layer" for `PLOT`/`LINE`/`BOX`/`VCLS`, and clears it. `layer` defaults to 0, `base` to 0 (layer 0) or $10000 (layer 1). |
| `VCTRL n` | Writes CTRL directly. Adds up as in the spec: 1 layer 0, 2 layer 1, 4 sprites, 8 palette-mapped VIC-II colours, 16 transparent VIC-II background. |
| `PRIO l0,l1,vic,spr` | Layer order: a priority of 0-3 for each source, higher in front ($20840). |
| `WIDE l,r,t,b` | Wide window: pixels or lines into the border on each side ($20842-45); 255 = all of it. |

`VMODE` presets:

| m | Screen | VRAM used |
|---|--------|-----------|
| 0 | layer off | none |
| 1 | 320x200 bitmap, 8-bit | 64,000 bytes at 0 (layer 0) or 65,536 (layer 1) |
| 2 | 320x200 bitmap, 4-bit, palette bank 0 | 32,000 bytes |
| 3 | 160x200 bitmap, 8-bit, double-width pixels | 32,000 bytes |
| 4 | 64x32 tile map, 8x8 tiles, 8-bit (tiles at +$2000) | map 4 KB + tiles |
| 5 | 640x200 bitmap, 4-bit (hires, X1) | 64,000 bytes |
| 6 | 320x200 bitmap, 2-bit (X2) | 16,000 bytes |
| 7 | 640x200 bitmap, 2-bit (hires, X1 + X2) | 32,000 bytes |
| 8 | 640x200 bitmap, 1-bit (hires, X1 + X3) | 16,000 bytes |
| 9 | 320x200 bitmap, 1-bit, foreground entry 1 (X3) | 8,000 bytes |

Presets 5-9 need the v3 features in brackets (`CAP_FEAT2`), and give
`ILLEGAL QUANTITY` without them.

**Decided 2026-11-29:** an optional base, `VMODE m,layer,base`, with the
defaults above. Two 8-bit screens take almost all of VRAM (128,000 of
131,072 bytes), so mode 1 on both layers leaves no room for sprites.

### Palette

| Statement / function | Effect |
|----------------------|--------|
| `PAL i,r,g,b` | Sets entry i to r,g,b (0-255 each). |
| `PALSAVE` | Copies the whole palette (1 KB) to VRAM $1FC00-$1FFFF by DMA. |
| `PALFADE first,last,level` | Sets entries first-last to the saved colours times level/16 (0 = black, 16 = saved). Write it in a loop with `VSYNC` for a fade. About one frame of CPU time for all 256 entries. |

**Decided 2026-11-29:** `PALSAVE` takes the top 1 KB of VRAM
($1FC00-$1FFFF), since XRAM may be absent.

### Layers

| Statement | Effect |
|-----------|--------|
| `LAYER n,mode,base[,tiles[,mapw,maph[,stride[,bank]]]]` | Full layer setup ($20800/$20820). `mode` takes the spec's values: 0 tile4, 1 tile8, 2 bitmap4, 3 bitmap8, +4 16x16 tiles, +8 double width. `mapw`/`maph` are tile counts: 32, 64, 128 or 256. |
| `SCROLL n,x,y` | Sets layer n's scroll offsets (0-65535). |
| `TILE n,col,row,t[,flags]` | Writes one tile-map entry. Flags: 1 flip X, 2 flip Y, 16*bank for 4-bit tiles. |

### Drawing (on the drawing layer, bitmap modes only)

| Statement | Effect |
|-----------|--------|
| `VCLS [c]` | Fills the drawing layer with colour c (default 0) by DMA. |
| `PLOT x,y,c` | One pixel. 4-bit modes write the right nibble. |
| `LINE x1,y1,x2,y2,c` | Bresenham line, drawn by the CPU. |
| `BOX x1,y1,x2,y2,c[,f]` | Outline; with f = 1, filled by DMA (2D fill). |

`PLOT`/`LINE` on a tile layer give `ILLEGAL QUANTITY`. Coordinates are
clipped to the bitmap.

### Sprites

| Statement | Effect |
|-----------|--------|
| `SPRITE n,x,y,pat,w,h[,attr]` | Defines sprite n (0-127) and switches it on. `pat` is the pattern's VRAM address, a multiple of 32. `w`, `h` are 8/16/32/64. `attr` uses the spec's bits: palette bank, +16 8-bit, +32 double width, and as bits 8-15 the flags +256 flip X, +512 flip Y, +1024 behind. |
| `SPRITE n,x,y` | Moves sprite n only. It reads back the size and flag bits, so they are kept. |
| `SPROFF n[,m]` | Switches off sprite n, or sprites n-m. |
| `SPRGROUP n,groups,hits` | Collision groups (spec "Collisions"). |

Sprites need CTRL bit 4 (`VCTRL`). `SPRITE` sets it automatically the first
time.

### Memory and blitter

| Statement | Effect |
|-----------|--------|
| `VPOKE a,b[,b...]` | Writes bytes from port address a (VRAM below $20000, registers above), one step at a time. Replaces the GOSUB 1000 loop. |
| `XPOKE a,b[,b...]` | Writes bytes to XRAM. Goes through descriptor 3 from $CF00, up to 255 bytes in one statement. |
| `BLIT ss,src,ds,dst,len[,h,sstride,dstride[,trans]]` | One DMA job, waited for. Without h it is a linear copy of len bytes. With h it is 2D (len = width). With trans it is a masked copy: bytes equal to trans are skipped. |
| `BFILL ds,dst,len,v[,h,dstride]` | Fill, linear or 2D. |
| `VSYNC [n]` | Waits for n frame changes (default 1), using FRAME $D04B. |
| `VTEXT 80` / `VTEXT 40` | VX80's 80 or 40 columns (section 13), as `SYS 36864` and `SYS 36867`. `?VX80 NOT FOUND ERROR` when VX80 is not at $9000 (it is found by the bytes `VX80` at $9009), `?ILLEGAL QUANTITY ERROR` for any other width. The first token after v1's, $EA, a statement after the functions. Built 2026-12-05. |
| `VLOAD "name",dev,ds,dst[,skip]` | Loads a file straight into VRAM or XRAM, 256 bytes at a time through $CF00, so pictures bigger than C64 RAM load. Skips the first `skip` bytes, default 2 (a load address); `skip` 0 loads the whole file. KERNAL errors (`FILE NOT FOUND`, `DEVICE NOT PRESENT`) stop the program as for `LOAD`. Decided 2026-11-29: the optional argument rather than a guess. |

Optional blitter operations (expand, remap, scaled, mirror, lists) are left
for a later VIC-X BASIC. `BLIT` could take an operation code later without breaking v1
programs.

### Functions

| Function | Returns |
|----------|---------|
| `VPEEK(a)` | The byte at port address a. |
| `XPEEK(a)` | The byte at XRAM address a, read by DMA into $CF00. |
| `VX(n)` | Capabilities. n = 0 is 1 when VIC-X is present and unlocked, else 0, and never gives an error. n = 1 VRAM in KB, 2 XRAM in MB, 3 sprite entries, 4 sprites per line, 5 feature bits, 6 blitter bits, 7 spec version. |
| `HIT(n)` | The first sprite that collided with sprite n in the last frame (collision list $20900), or -1. `HIT(-1)` is the number of pairs in the list. |
| `VBUSY(0)` | 1 while the blitter runs. Wedge commands wait anyway; this is for user descriptors 0-2. |

## 6. Hex constants

`IEVAL` sees an operand that starts with `$` and reads up to six hex digits:
`VPOKE $20000,255,0,0`. Stock BASIC treats `$` in that position as a syntax
error, so no working program changes meaning.

A `$` right after a letter or digit is part of a name (`A$`), not a
constant. The tokeniser copies the digits after a constant's `$` as they
are, so `$DEF` is not crunched to `DEF`.

**Decided 2026-11-29:** no `%` binary constants for now. They would cost
about 40 bytes, and both parts of the wedge are full.

## 7. Tokens

Our tokens start at $CC, the first one free after the ROM's $CB (`GO`).
Statements come first, then functions, so dispatch is a range check.

| Token | Keyword | Token | Keyword |
|-------|---------|-------|---------|
| $CC | VXON | $DB | BOX |
| $CD | VXOFF | $DC | SPRITE |
| $CE | VMODE | $DD | SPROFF |
| $CF | VCTRL | $DE | SPRGROUP |
| $D0 | PRIO | $DF | VPOKE |
| $D1 | WIDE | $E0 | XPOKE |
| $D2 | PALSAVE | $E1 | BLIT |
| $D3 | PALFADE | $E2 | BFILL |
| $D4 | PAL | $E3 | VSYNC |
| $D5 | LAYER | $E4 | VLOAD |
| $D6 | SCROLL | $E5 | VPEEK (function) |
| $D7 | TILE | $E6 | XPEEK (function) |
| $D8 | VCLS | $E7 | VX (function) |
| $D9 | PLOT | $E8 | HIT (function) |
| $DA | LINE | $E9 | VBUSY (function) |
| | | $EA | VTEXT (after v1) |

Statements are $CC-$E4 (25), functions $E5-$E9 (5), then the later statements
from $EA (`VTEXT`, so `IGONE` checks $EA as well), well within $CC-$FE
(51 tokens), so about 20 are left. `$FF` (pi) is untouched.

Tokeniser rules, checked against the ROM keyword list:

- Our table is searched **before** the ROM table, and longer keywords come
  before their prefixes: `PALSAVE` and `PALFADE` before `PAL`, `SPROFF` and
  `SPRGROUP` before `SPRITE`, `VXON` and `VXOFF` before `VX`. (The table
  above is in dispatch order; the search table is a separate list.)
- No ROM keyword is a prefix of any of ours, and none of ours is a prefix
  of a ROM keyword, so no existing keyword changes. (Checked by script against
  all 76 ROM keywords; rerun the check whenever the table changes.)
- Our keywords have no abbreviations (letter plus shifted letter). Three
  of the ROM's would otherwise become ours, because our table is searched
  first: `lI` (`LIST`) would be `LINE`, `pR` (`PRINT#`) `PRIO`, and `sP`
  (`SPC(`) `SPRITE`. A program with only ROM keywords, abbreviated or not,
  crunches to exactly the bytes stock BASIC gives (`tests/basic/b14`).
- As with any BASIC keyword, a variable name can no longer contain one:
  `BOXES` becomes `BOX` + `ES`, `PALE` becomes `PAL` + `E`. This goes in the
  documentation.
- Tokens $CC-$FE are also used by Simons' BASIC, Final Cartridge III BASIC
  and others, so VIC-X BASIC cannot run alongside them. A program saved with
  VIC-X BASIC tokens LISTs as other keywords under another extension.

## 8. Examples in the new syntax

The spec's "A 256-colour bitmap drawn by the blitter":

```basic
10 VXON
20 VMODE 1
30 FOR I=0 TO 255:PAL I,I,255-I,128:NEXT
40 FOR Y=0 TO 199 STEP 8:BOX 0,Y,319,Y+7,Y,1:NEXT
50 LINE 0,0,319,199,255
60 GET K$:IF K$="" THEN 60
70 VXOFF
```

A sprite moving across the screen:

```basic
10 VXON:VCTRL 4
20 BFILL 1,$10000,256,7
30 SPRITE 0,0,100,$10000,16,16,16
40 FOR X=0 TO 300:SPRITE 0,X,100:VSYNC:NEXT
```

A fade-out:

```basic
100 PALSAVE:FOR L=16 TO 0 STEP -1:PALFADE 0,255,L:VSYNC 2:NEXT
```

## 9. Size and effort estimates

These are inferences, not measurements.

| Part | Bytes |
|------|------:|
| Installer stub, vectors, banner | 200 |
| Tokeniser, LIST, dispatch, errors, hex | 700 |
| Keyword table | 220 |
| Argument helpers (24-bit, comma lists, port setup, DMA job) | 350 |
| Setup, palette, layers | 600 |
| Drawing (`LINE` is the biggest) | 500 |
| Sprites, memory, blitter, `VLOAD` | 600 |
| Functions | 200 |
| **Total** | **about 3.4 KB** |

Effort: about 1-2 weeks for everything above except `VLOAD`, `PALFADE` and
the drawing commands, which add about a week.

**Measured (2026-11-29):** 5,779 bytes, 3,752 at $C000 and 2,027 at $9800,
with the v3 presets and depths. The estimate missed by 70%. The largest
routines are `SPRITE` (351 bytes), `VMODE` (about 330), the filled `BOX`
(314), `LINE`'s Bresenham (290), `VLOAD` (279), `LAYER` (255), the
tokeniser (279) and the pixel address for every depth (226).

## 10. Testing

**Built (2026-11-29):** `tests/run-basic.py` runs the `tests/basic/b*.bas`
programs in the VICE fork. It autostarts `VXBASIC.PRG`, types the program
with `-keybuf`, and reads the result from the debug cartridge. There are
19 runs: install (by the PRG and by VICE's host install), the top of
memory after a host install, tokeniser (every keyword, and the stock bytes for ROM
lines), `LIST`, the three errors, drawing at every depth, setup, sprites,
memory and blitter, `VLOAD`, and the three examples of section 8 with
screenshot pixels. Still to do: the other spec examples, the run on the
MiSTer, and the stock-compat run with the wedge loaded.

The plan was:

- A `tests/basic/` set of BASIC programs: the spec's six examples rewritten,
  plus one test per command. Each is run headless in the VICE fork with an
  exit screenshot, as the demo captures were, and compared with a reference
  PNG, so the same suite also runs on the MiSTer through
  `tests/hw/run_demo.py`.
- Tokeniser round trip: type, `LIST`, save and reload every keyword, and
  check that a program using only ROM keywords crunches to exactly the same
  bytes as without the wedge.
- Stock check: with the wedge loaded but `VXON` never run, the existing
  stock-compat suite must still pass (`tests/stock-compat.py`).

## 11. Built-in install from XRAM

> **Superseded 2026-11-28** (v3-plan.md section 1.4): the host installs
> VIC-X BASIC by writing C64 RAM, as the TRX64 core's app does. The XRAM
> image, the `$42` trigger, CAP_FEAT bit 5 and the status bit below are not
> in the spec. The section is kept for the record.

The core keeps a copy of the VIC-X BASIC image in XRAM. On request, the
DMA engine copies it into C64 RAM and writes the BASIC vectors. Nothing is
loaded, and the CPU runs no code to do it. This is a hardware and spec
feature: VIC-X BASIC itself is the same image as the `.prg` and `.crt`.

### 11.1 Trigger

- While VIC-X is unlocked, writing **$42 ("B") to $D06F** asks for the
  install. From BASIC, unlocking and installing is one line:
  `POKE 53359,86:POKE 53359,88:POKE 53359,33:POKE 53359,66`
- Today a $42 written while unlocked does nothing. In the VICE fork it only
  resets the partial-unlock counter (`vicx.c:870-885`). The spec would
  define $42 and reserve every other value except $00 and the three key
  bytes.
- The plain unlock **never** installs anything. Every VIC-X program
  unlocks, and many use $C000-$CFFF or their own vectors.
- While locked, $42 to $D06F stays a stock $D02F write: no effect.
- ROM POKE's dummy read of $D06F before the write is harmless.

### 11.2 The image in XRAM

| Item | Choice |
|------|--------|
| Where | The **top 4 KB of XRAM**: XRAM size - $1000 (for 16 MB, $FFF000). REU programs and REU size detection mostly use the bottom of each 64 KB bank, so the top is the least likely place to be overwritten. |
| Format | An 8-byte header (magic `VXB1`, a length, a 16-bit sum), then the code and data for $C000 as they are after installation (variables already set), then the 12-byte vector block for $0300-$030B. If the RESTORE hook is adopted (section 3), also 2 bytes for $0318. |
| Who puts it there | **MiSTer**: the core loads `vxbasic.bin` from the SD card when the core starts, through the same download path as the boot ROMs, and writes it to XRAM. **VICE**: a resource names the file and the fork writes it into REU memory at reset. Both behave the same way, including being overwritable by REU programs. |
| No XRAM | When XRAM size is 0 (no REU), the feature is absent. |

### 11.3 What the install does

1. Wait until the DMA engine is idle. It is a DMA job like any other, using
   an internal descriptor, so descriptors 0-3 are left alone.
2. Read the header. Without a valid magic number, stop: **nothing in C64
   RAM is touched**.
3. Copy the body to $C000, adding up the bytes as they pass.
4. Only if the sum matches, copy the vector block to $0300-$030B (and
   $0318). The vectors go last, so a damaged image never activates.
   BASIC reads the vectors before every statement, so the new keywords
   work from the next statement on.
5. Set a result in a new status bit (below).

The copy is about 4 KB, XRAM to C64 RAM. The CPU is stalled for a few
milliseconds while BA is held, as with any DMA into C64 RAM.

### 11.4 Registers and detection

- **CAP_FEAT bit 5 ($20) = BASIC image present**: XRAM exists and a valid
  header is at the top. The header is re-checked at reset and on every
  install request, because a REU program may have overwritten the image.
- **CTRL is not touched.** The install result is reported in a new
  read-only status bit. **[decide]** Bit 7 of `$D047` (CAP_FEAT) as "last
  install succeeded", or a status bit in one of `$D05C-$D05F`, if
  they are still unassigned?
- Software check, no new register needed: after installing, `PEEK(776)`
  and `PEEK(777)` (IGONE, $0308) point into $C0xx.

### 11.5 Costs and trade-offs

- FPGA: no block RAM. A small sequencer drives the existing DMA engine,
  plus the sum and the header check: estimated under 300 LUTs. That
  matters on the XC7A50T, where the TRX64U study found block RAM nearly
  full.
- The built-in version is whatever `vxbasic.bin` is on the SD card, so
  MiSTer users can update it without a new core. On a machine whose
  firmware fixes the file, the `.prg` still works and replaces it.
- REU software can overwrite the image. The check in step 2 makes that safe
  but not invisible: the install then fails, and CAP_FEAT bit 5 reads 0.
  Reloading the image needs a core restart.
- Optional in the spec: small builds (a Kawari Lite, a squeezed C64
  Ultimate build) can leave it out, and CAP_FEAT bit 5 tells programs so.

## 12. Kawari compatibility: one engine, two front-ends

Source: [kawari.md](kawari.md) part B, which has the register facts with
references into the Kawari repo. This is a hardware design, not part of
VIC-X BASIC. The goal is that programs written for the VIC-II Kawari run on
VIC-X machines: 80-column BASIC, the Novaterm and StrikeTerm drivers, and
the Kawari demos and utilities.

**Approach.** There is no second implementation. VIC-X gains a few
optional, general features (12.3) that cover what Kawari does. A thin
**Kawari front-end** then turns Kawari register writes into the same
engine state a VIC-X program would set up: layers, ports, palette and DMA
descriptors. Every pixel is drawn, and every byte moved, by the one VIC-X
engine, in VICE and in the MiSTer core alike.

```
   VIC-X registers ($D040-$D06F) ─┐
                                   ├─► VIC-X engine: VRAM, ports, palette,
   Kawari front-end ($D02F-$D03F) ─┘   layers, sprites, DMA/blitter, maths
```

### 12.1 What Kawari and VIC-X share already

| Kawari | VIC-X today |
|--------|-------------|
| 64 KB video memory | VRAM $00000-$0FFFF |
| Ports A/B with auto-increment or decrement | Ports 0/1 with step codes (decrement = the step's BACK bit) |
| 16 RGB palette entries, VIC-II colours through them | Palette entries 0-15, CTRL bit 3 |
| Palette writes at any raster line (the `krps` demo) | Palette writes take effect at once: `tests/t29_palette_split.s`, passing on the MiSTer (`tests/build/mister_baseline_t77.txt:32`). kawari.md lists this as a conflict, but that came from an old README progress note. |
| 320x200x16 and 160x200x16 bitmaps | 4-bit bitmap layer; double-width pixels |
| DMA copy and fill, C64 RAM to and from video memory | The DMA engine: C64 RAM, VRAM, XRAM, linear or 2D |
| Blitter with a transparent colour | Masked 2D copy |
| DMA interrupt | IRQ_STAT bit 1 |
| Extensions locked until a program unlocks them | The same, at $D06F |

### 12.2 What only Kawari has

- 640-pixel modes: 80x25 text, and a 640x200 4-colour bitmap.
- 1- and 2-bit pixels.
- A blitter that works to the pixel, with OR, AND and XOR.
- A maths unit: 16x16 multiply, 16/16 divide.
- Indexed port access: read or write at an offset without moving the
  address (the IDX registers).
- Badlines switched off while a hires mode is on.
- Colour 0 is opaque. In VIC-X it is transparent.
- The Kawari-specific parts: its register layout, the overlay register
  file, flash/EEPROM/SPI, composite and VGA tuning.

### 12.3 Additions to VIC-X

Each addition is optional, with a capability bit, so small builds can leave
it out. Each is useful to VIC-X programs too, not only to Kawari mode.

| # | Addition | Use in VIC-X | Covers in Kawari | Spec change |
|---|----------|--------------|------------------|-------------|
| X1 | **Hires layer width**: a layer at 640 pixels across, two pixels per lores pixel, with its own double-rate pixel path | 640-wide desktops (the GEOS-style demo), fine text | modes 011 and 000 | Layer mode byte bit 7 (reserved today); capability bit "hires layers" |
| X2 | **2-bit bitmap** layer mode, with a palette bank | Cheap 4-colour screens at 640 pixels | 640x200x4 (mode 011) | Layer mode byte bits 5-6 = 01 (reserved today), an "extended mode" field |
| X3 | **Text layer mode**: 1-bit 8x8 characters from a character set in VRAM, a screen matrix, and an attribute byte per cell (foreground, background, reverse, underline, blink, alternate set), plus a hardware cursor | 80-column text, status lines and windows over the layers | 80x25 text (mode 000) | Extended mode bits 5-6 = 10; cursor and blink rate in spare layer-setup bytes |
| X4 | **Opaque colour 0** bit per layer | Full-screen bitmaps that use all 256 colours | Kawari's opaque colour 0 | Layer mode byte bit 4 (done in v3 step 4) |
| X5 | **Pixel blitter**: x in pixels for 1/2/4-bit layers (sub-byte shifting), with OR, AND and XOR as well as copy | Cursors, XOR selection boxes, text drawn into 4-bit bitmaps, GEOS-style windows | The Kawari blitter | New DMA operation codes 7-8; capability bits in CAP_BLIT |
| X6 | **Maths unit**: 16x16 multiply (signed and unsigned), 16/16 divide with remainder and a divide-by-zero flag, in the register space | 3D, rotation, scaling and fixed-point code | Kawari maths | New register-space block; capability bit |
| X7 | **Port offset**: each port gets an 8-bit offset register; a read or write at "address + offset" leaves the address where it is | Structured data such as sprite table entries without resetting the address | The IDX registers | Two new direct registers, or two in the register space |
| X8 | **No-badlines control bit**, opt-in, honoured only while the VIC-II's own graphics are hidden behind the layers | About 5% more CPU for programs that draw everything with layers | Badlines off in hires modes | A CTRL bit (bit 5). It changes CPU timing, so it is the riskiest addition |

The layer mode byte's bits 4-7 were reserved in v1 (bit 4 is now X4),
so X1-X4 use up exactly those four bits and old programs, which write 0
there, are unaffected. CTRL bit 5 and DMA operation codes 7-8 are also
unused today.

X1-X3 share one piece of hardware, the double-rate pixel path. That is the
biggest single job in the plan, and it is built once.

### 12.4 The Kawari front-end

This is the only Kawari-specific code. It owns no pixels.

| Piece | What it does |
|-------|--------------|
| Unlock | "VIC2" (86 73 67 50) at $D03F; bit 7 relocks; relocks on reset, which Kawari itself does not do |
| Register decode | $D02F-$D03F, only while Kawari mode is unlocked; not at their mirrors in $D040-$D07F |
| Mode translation | VIDEO_MODE1/2 writes become a layer setup: text mode becomes a hires text layer (X1+X3), 640x200x4 a hires 2-bit bitmap (X1+X2), 320 and 160 pixel modes a 4-bit bitmap (with double width for 160), all with opaque colour 0 (X4) and badlines off if asked (X8) |
| Video memory | Kawari's 64 KB is VRAM $00000-$0FFFF; ports A/B use VIC-X ports 0/1; IDX uses the port offset (X7) |
| Overlay registers | A 256-byte register file: magic "VIC2", VERSION, a variant name such as "VICX", honest CAP bits. Palette writes at 0x40-0x7F go to entries 0-15, 6 bits scaled to 8 |
| DMA | Kawari's DMA registers become a VIC-X descriptor, using CIA2's bank bits for C64 RAM addresses; "done" is reported through IDX; the interrupt is mirrored to $D019/$D01A bit 4, live only while Kawari mode is unlocked |
| Blitter and maths | Passed to X5 and X6 |
| $D030 | Belongs to Kawari's maths while Kawari mode is unlocked, otherwise to the MiSTer core's turbo register |
| Flash, EEPROM, SPI, composite, VGA | Stubs: report the SPI and persistence locks as on, store and read back tuning values, never touch the host's flash |

### 12.5 Rules

- **Stock behaviour untouched.** Until "VIC2" reaches $D03F, every address
  behaves as a stock VIC-II.
- **Exclusive in v1.** While Kawari mode is unlocked the VIC-X unlock is
  refused, and the reverse, so one front-end owns the engine at a time.
  Because there is only one engine, this can be relaxed later. For example,
  a Kawari 80-column driver could share the screen with VIC-X sprites.
- **Licence.** The front-end and the additions are written from Kawari's
  documentation (`doc/REGISTERS.md`), not from its GPL-3.0-only HDL, so
  VICE and the MiSTer core keep their licences.
- **Identity.** The variant name and CAP bits must make it plain this is
  not a Kawari board, so the Kawari `config` and `flash` utilities never
  try to flash it. That is worth agreeing with the Kawari author.

### 12.6 Phases and effort

These are inferences. kawari.md's estimates were VICE 4-6 weeks and MiSTer
8-13 weeks, mostly Kawari-only work. In this plan the total is similar, but
most of it becomes VIC-X features.

| Phase | Contents | VICE | MiSTer |
|-------|----------|------|--------|
| 1 | X4, X6, X7. The front-end: unlock, overlay, the 320/160 modes, DMA translation, stubs, $D030, IRQ bit 4 | 1-2 weeks | 2-3 weeks |
| 2 | X5 (pixel blitter), X8 (no badlines) | about 1 week | 2-3 weeks |
| 3 | X1-X3: the double-rate pixel path, the 2-bit and text layer modes; then the front-end's text and 640-pixel modes | 2-3 weeks | 3-5 weeks |

Phase 3 matters most for Kawari software, which is mostly 80-column text,
and it is now a VIC-X feature in its own right. On the MiSTer the build is
at 83% of the logic today, so phase 3 has to be measured early.

### 12.7 Interaction with VIC-X BASIC

- While Kawari mode is unlocked, `VX(0)` reads 0 and VIC-X BASIC commands
  report `VIC-X LOCKED`.
- VIC-X BASIC gets no Kawari commands. Kawari software brings its own
  drivers.
- Once X1-X3 exist, VIC-X BASIC can switch the 80-column editor on and off
  (section 13).

## 13. 80-column editor: software, not hardware

The hardware provides only the text layer (X1 + X3). The editor itself, the
code that prints, scrolls and reads typed lines, is software, so it costs
the FPGA nothing. It is delivered the same opt-in ways as VIC-X BASIC.

### 13.1 Two editors

- **Kawari's own** `80col-51200` (2 KB at $C800): runs unchanged in Kawari
  mode through the front-end. It is GPL-3.0-only, so we point users to it
  and don't ship it with our own code.
- **A VIC-X editor** (`VX80`) on the native text layer, written by us.
  Programs unlock VIC-X, not Kawari, so VIC-X BASIC and VIC-X programs can
  use it.

### 13.2 VX80 design

| Item | Choice |
|------|--------|
| Hooks | KERNAL CHROUT ($0326) and CHRIN ($0324) for the screen device; the keyboard stays in the KERNAL |
| Text | 80x25 cells held in VRAM, not in C64 RAM: 2,000 bytes of screen matrix, 2,000 of attributes, and a 2 KB character set, copied from the character ROM by the CPU at
  install time (DMA cannot read ROM) |
| Scrolling and clearing | DMA copy and fill, so no CPU time goes on moving text |
| Cursor and blink | The text layer's hardware cursor and blink attribute; no IRQ code |
| Line input | Reads the logical line back from VRAM through a port, as the KERNAL editor does from screen RAM |
| Switching | `C=` + F1 swaps 40 and 80 columns; with VIC-X BASIC loaded, `VTEXT 80` and `VTEXT 40` do the same (`VTEXT`, the first token after v1's, $EA; built 2026-12-05) |
| Size | Estimated 2-2.5 KB of code |

### 13.3 Where it lives

VIC-X BASIC fills $C000-$CEFF and $9800-$9FFF, so VX80 goes at
**$9000-$97FF** (decided 2026-12-02, built in `vx80/`: 1,973 bytes with
its variables). The installer lowers the top of BASIC (MEMSIZ,
$0037-$0038) to $9000, which leaves 34,815 bytes for BASIC, with or
without VIC-X BASIC. Both can then be installed together. Its screen is in
the top 8 KB of VRAM, $1E000-$1FFFF; `vx80/README.md` has the details.
Kawari's own editor at $C800 cannot run alongside VIC-X BASIC, but it only
runs in Kawari mode, where VIC-X BASIC is locked out anyway.

### 13.4 Delivery

- **`VX80.PRG`**: `LOAD"VX80",8` then `RUN`.
- **Cartridge**: the VIC-X cartridge (section 14) installs VX80 at
  power-on, together with VIC-X BASIC and the fast loader.
- **XRAM install** (section 11): a second image in XRAM, installed by
  writing $45 ("E") to $D06F while unlocked. The top of XRAM then holds a
  small directory of images rather than a single one.

None of these routes takes FPGA space, so even the smallest build that has
the text layer can run an 80-column editor.

## 14. The VIC-X cartridge

One cartridge image, `VICX.CRT`, carries the software parts of VIC-X so
they're ready at power-on without a load step.

- **Phase 1 (base):** VIC-X BASIC (sections 1-10), the VX80 80-column
  editor (section 13), and a fast `LOAD` for the 1541, 1570, 1571 and 1581.
- **Phase 2 (optional):** the tools in 14.9.

The `.prg` versions stay available. The cartridge is a convenience, not the
only route.

### 14.1 Principles

- **No UI at start-up.** At power-on the cartridge installs what is
  configured and drops straight into BASIC. It prints at most one line
  under the BASIC banner, and that line can be switched off.
- **Configuration only on request**: by a command or by a key held at
  reset (14.5).
- **A way out to a stock C64**: hold `C=` at reset and the cartridge
  switches itself off before anything is installed.
- **VIC-X stays locked.** The cartridge unlocks VIC-X only to detect it,
  then relocks. Nothing is visible until a program, VIC-X BASIC (`VXON`) or
  the editor (`VTEXT 80`) asks for it.
- **Works on a stock C64.** Without VIC-X hardware, VX80 is skipped, VIC-X
  BASIC commands report `VIC-X NOT FOUND`, and the fast loader works as on
  any C64.
- **Minimum resident RAM.** Only code that must run while BASIC runs stays
  in RAM. Everything else runs from ROM through a small stub.

### 14.2 Cartridge type: Magic Desk

| Need | Why Magic Desk |
|------|----------------|
| Coexists with the REU, which is XRAM | It uses only $DE00 (bank select, bit 7 switches the ROM off). EasyFlash's RAM at $DF00 collides with the REU's registers at $DF00-$DF0A, so EasyFlash is ruled out |
| ROM can be switched off | Write $80 to $DE00. BASIC keeps all its RAM |
| ROM can be switched back in for the loader and the configuration screen | Write the bank number to $DE00 |
| Room | 8 KB banks at $8000; images of up to 128 KB |
| Supported everywhere | VICE (`.crt` type 19), the MiSTer C64 core, the Ultimate's cartridge menu; real hardware through flash cartridges such as the Kung Fu Flash. **[verify]** that the MiSTer core and the C64 Ultimate allow an REU and a Magic Desk cartridge at the same time |

### 14.3 ROM layout (phase 1)

| Bank | Contents |
|------|----------|
| 0 | Start-up code, the installer, the fast loader's C64 side, and the drive code for the 1541/1570/1571 and 1581 families |
| 1 | The VIC-X BASIC image (for $C000) and the VX80 image (for $9000) |
| 2 | The configuration screen |

That is 24 KB in a 32 KB image (estimated). Phase 2 adds banks.

### 14.4 Start-up sequence

The KERNAL finds the cartridge's "CBM80" signature at $8004 early in reset,
before it has set up the I/O chips, cleared memory or set its vectors, and
jumps to the cartridge. The cartridge then:

1. Sets up the I/O chips (IOINIT), so it can read the keyboard.
2. Reads the keyboard matrix directly:
   - **`C=` held: stock start.** Write zeros to the RAM under $8004-$8008
     (writes pass through the ROM to RAM), so a stale "CBM80" left in RAM
     can't be found again, switch the ROM off and restart the KERNAL reset.
     The machine then comes up exactly as a C64 without the cartridge.
   - **`CTRL` held: open the configuration screen** (14.5), then go on.
3. Does the rest of the KERNAL's set-up: RAMTAS, RESTOR, CINT.
4. Detects VIC-X: unlock, check the ID bytes and the capability bits
   (including the text layer, X1+X3 in section 12.3), then relock.
5. Installs what is configured:
   - VIC-X BASIC to $C000-$CFFF;
   - VX80 to $9000-$9FFF, lowering the top of BASIC by 4 KB, but only if
     the text layer is present;
   - the stub at $02A7-$02FF, with the `LOAD` vector ($0330) pointed at it.
6. Starts BASIC (its cold start), which prints the usual banner and the
   free bytes. The cartridge prints one line below it, for example
   `VIC-X CART 1.0 - CART FOR SETUP`, unless that is switched off.
7. Leaves the ROM switched off. It comes back in only through the stub.

### 14.5 Configuration screen

The configuration screen runs from ROM bank 2 and returns to BASIC without
touching the program in memory. Two ways in:

- **The `CART` command** (a VIC-X BASIC token after v1's, $EB, after `VTEXT` at $EA), or **`SYS 679`** ($02A7,
  the stub's entry) if VIC-X BASIC isn't installed.
- **`CTRL` held at reset.**

Settings in phase 1:

| Setting | Default |
|---------|---------|
| Install VIC-X BASIC | on |
| Install VX80 | on (skipped without a text layer) |
| VX80 starts in | 40 columns, so VIC-X stays locked until you switch |
| Fast loader | on |
| Fast loader for device numbers | 8-11 |
| One-line banner | on |

**Where the settings are kept:** a small block in XRAM, next to the image
directory of section 11. It survives a reset but not power-off (unless the
core saves the REU image), and power-on brings back the defaults.
Without XRAM, the defaults are used at every reset.
**[decide]** Also allow saving the settings to a file on disk, or as a
MiSTer core menu option?

### 14.6 Memory use (phase 1)

| Address | Use |
|---------|-----|
| $02A7-$02FF (89 bytes) | The stub: switches a ROM bank in, calls into it, switches it out; and the `LOAD` vector's target |
| $9000-$9FFF | VX80, with BASIC's top lowered to $9000 (34,815 bytes free) |
| $C000-$CEFF | VIC-X BASIC |
| $CF00-$CFFF | The VIC-X BASIC buffer |
| ROM | The fast loader, the drive code and the configuration screen, never copied to RAM |

Without VX80, BASIC keeps all 38,911 bytes.

**The $8000-$9FFF rule.** While a ROM bank is switched in, it hides the RAM
at $8000-$9FFF, which includes VX80. Writes still go to the RAM underneath,
so loading into that range works. Anything that prints during a load
("SEARCHING", "LOADING", errors) has to be done with the ROM switched out:
the stub switches out, calls CHROUT and switches back in.

### 14.7 The fast loader

This grows out of the demos' loader, `demos/lib/fastload.inc`, which
handles the 1541 and 1581 already and is tested in VICE with true drive
emulation (`tests/fastload_check.py`).

| Change | Notes |
|--------|-------|
| Replace `LOAD` | The `LOAD` vector ($0330) goes to the stub. Any file by name, `*`, `,8` and `,8,1`, the end address in $AE/$AF, `ST` set as the KERNAL does. `VERIFY` and `SAVE` stay with the KERNAL |
| 1570/1571 | A third drive ROM signature, and 2 MHz timing like the 1581's |
| Ordinary disks | The demos' disks have sectors about 122 ms apart (`tools/d64write.py`). Normal disks use interleave 10, about 95 ms on a 1541, so the drive code must read the next sector into a second buffer while it sends this one; otherwise each sector waits a whole turn |
| Sprites and interrupts | Save $D015, switch the VIC-II sprites off and interrupts off for the transfer, then restore both. VIC-X layers and sprites fetch from VRAM, so they don't disturb the timing. No VIC-X DMA may run during a transfer |
| Fallback | SD2IEC, the Ultimate's software drives, virtual drives, CMD devices and anything unknown: the KERNAL `LOAD`, unchanged |
| VIC-X BASIC | `VLOAD` uses the same loader through the stub and writes the bytes straight into a VIC-X port, so files bigger than C64 RAM load fast into VRAM or XRAM |

### 14.8 Phase 1 dependencies and effort

These are inferences.

| Part | Effort | Depends on |
|------|--------|------------|
| VIC-X BASIC | 2-3 weeks (section 9) | nothing new in hardware |
| VX80 | 1-2 weeks | **The text layer (X1 + X3, section 12.3) in VICE and the MiSTer core.** Until then the cartridge simply skips VX80 |
| General fast loader | 1-2 weeks | the existing `fastload.inc` |
| Cartridge framework and configuration screen | about 1 week | nothing new in hardware |

The cartridge can ship before the text layer exists, with VX80 switching on
automatically once a core reports the capability.

### 14.9 Phase 2 (optional)

All of these run from ROM through the stub unless marked resident. Each one
can be switched on or off in the configuration screen. None of them shows
at start-up.

| Tool | Resident? | Notes |
|------|-----------|-------|
| DOS wedge: `@`, `@$` (directory without losing the program), `/`, `↑`, `←` | about 0.5 KB, or through the stub | Shows in 80 columns under VX80 |
| Machine-code monitor | no | Assembler, disassembler, dump, fill, compare, hunt, breakpoints, plus VIC-X memory spaces: `V` VRAM, `R` register space (named views of the palette, layers, sprite table and DMA descriptors), `X` XRAM; start a DMA job and look at the result |
| VIC-X info and self-test | no | Version, capability bits, VRAM, XRAM, sprite limits, optional blitter operations; quick checks of the ports, palette, DMA and XRAM |
| File browser | no | Browse a disk, run with the fast loader. Opened by command, never at start-up |
| RAM disk in XRAM | about 1.5 KB | A pretend drive (for example device 7) at DMA speed. Needs a size limit and a header REU programs can keep out of, and shares XRAM with the image directory. Lost at power-off unless the core saves the REU image |
| BASIC toolkit | about 1.5 KB | `OLD`, `RENUMBER`, `AUTO`, `DELETE`, `FIND`, function keys |
| Picture viewer, palette editor | no | `VIEW "file"` for the gallery's formats; edit and save palettes |

Resident phase 2 parts go through the stub where they can. Otherwise they
need another 4 KB taken from the top of BASIC: $8000-$8FFF. That area is
hidden while the ROM is in, so code there must never call into the ROM
itself.

**Left out:**

- A freezer: it needs a cartridge button and NMI hardware.
- Fast `SAVE`: custom write code risks corrupting disks.
- JiffyDOS-style serial speed-ups: they need a replacement drive ROM.
- Kawari's 80-column editor: GPL-3.0-only, so it isn't bundled.
- Any change to the KERNAL or BASIC ROM.

## 15. Open questions

1. ~~$C000, or under the BASIC ROM?~~ Decided: $C000 plus $9800-$9FFF,
   BASIC 2 KB smaller. (section 2)
2. ~~RUN/STOP-RESTORE runs `VXOFF`?~~ Deferred: no room. (section 3)
3. ~~`VMODE` default VRAM layout, and an optional base.~~ Decided: optional
   base. (section 5)
4. ~~`PALSAVE` in the top 1 KB of VRAM?~~ Decided: yes. (section 5)
5. ~~`VLOAD` and the 2-byte load address.~~ Decided: optional skip count,
   default 2. (section 5)
6. ~~`%` binary constants?~~ Decided: not now. (section 6)
7. ~~Name style?~~ Decided 2026-12-05: keep it. `V`-prefixed (`VPOKE`,
   `VCLS`) where a name would read like a ROM or C128 keyword, plain words
   (`PLOT`, `BOX`, `SPRITE`) where there's no clash.
8. ~~Ship it?~~ Decided 2026-12-05: yes, on a disk image and in the spec's
   BASIC section.

Section 11 (XRAM install):

9. ~~Where to report the install result?~~ Superseded 2026-11-28: the host
   installs BASIC (v3-plan.md section 1.4), so there is no XRAM image and
   no register; a program checks IGONE (`PEEK(776)`/`PEEK(777)`).
10. ~~The top 4 KB of XRAM?~~ Superseded with 9.

Section 12 (Kawari compatibility):

11. ~~Adopt X1-X8 into the spec?~~ Decided 2026-12-05: yes, as optional
    features, each behind its capability bit (CAP_FEAT2, CAP_BLIT bit 5,
    CTRL bit 5 for X8), so v1 software and v1 builds are unaffected.
12. ~~Order: phase 3 first?~~ Settled by v3-plan.md section 2: X1-X3
    came before the blitter and the Kawari front-end.
13. ~~Keep X8?~~ Kept: built in step 10 of v3-plan.md (CTRL bit 5, CAP_FEAT2 bit 7) and released in VIC-X v2.0.
14. ~~Ask the Kawari author first?~~ Decided 2026-12-05: no. The front-end
    was written from Kawari's documentation and register behaviour, with
    none of its HDL, so it needs no permission. The flashing utilities are
    kept away by VIC-X itself (v3-plan.md section 8.2).

Section 13 (80-column editor):

15. ~~VX80 at $9000 with BASIC lowered by 4 KB, or somewhere else?~~
    Decided 2026-12-02: $9000-$97FF, 2 KB, so BASIC ends at $9000 with or
    without VIC-X BASIC (section 13.3).

Section 14 (cartridge):

16. Keep the settings only in XRAM, or also save them to a disk file or a
    MiSTer core menu option? (14.5)
17. The banner line: on by default, or off?
18. Which drives does the fast loader support beyond the 1541/1570/1571/1581
    families (CMD FD/HD, others), or do they keep the KERNAL `LOAD`?
19. Which phase 2 tools come first? The recommendation is the DOS wedge,
    the monitor, and the info/self-test screen.
