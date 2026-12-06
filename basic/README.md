# VIC-X BASIC

A BASIC V2 extension for VIC-X: 25 statements and 5 functions for the
layers, palette, sprites, blitter and VRAM, so the spec's BASIC examples
take a few lines without POKE arithmetic. The design, with every command,
is [notes/basic-extension.md](../notes/basic-extension.md) sections 1-10.

## Build

    python build.py

needs ca65/ld65 (cc65; `VICX_CC65` names the directory). It writes:

| File | What it is |
|------|------------|
| `build/vxbasic.prg` | `LOAD"VXBASIC",8` then `RUN`: installs, prints `VIC-X BASIC 1.0`, does `NEW` |
| `build/vxbasic.bin` | for a host install: load address `$9800`, then 14,080 bytes up to `$CEFF` (zeros at `$A000-$BFFF`); the 12 bytes at `$C000` are the values for `$0300-$030B` |

## The disk

    python disk.py

writes `build/vxbasic.d64` (needs VICE's `c1541`; `VICX_C1541` names it):
`VXBASIC`, `VX80` and the programs in `examples/`. `LOAD"VXBASIC",8` and
`RUN`, then `LOAD"VX80",8` and `RUN` for 80 columns (either order), then
load an example:

| Program | What it shows |
|---------|---------------|
| `BITMAP` | a 256-colour bitmap: a palette ramp, boxes and a line (any key ends it) |
| `SPRITE` | a 16x16 sprite moved across the screen, one step a frame |
| `FADE` | the palette faded out and back with `PALSAVE` and `PALFADE` |
| `80COL` | `VTEXT 80` and a table in 80 columns (needs VX80) |

`disk.py` tokenises the examples itself, by the wedge's rules: VIC-X
keywords before the ROM's, `$` hex constants copied as they are. It gives
the same bytes as the wedge for every line of `tests/basic/b02_tokens.bas`.

## Memory

| Range | Use |
|-------|-----|
| `$C000-$CEFF` | the front end: vectors, tokeniser, `LIST`, dispatch, argument parsing, most commands, the functions |
| `$CF00-$CFFF` | `VLOAD`, `XPOKE` and `XPEEK` buffer |
| `$9800-$9FFF` | the back end: drawing, `SPRITE`, tables, variables |
| `$FB-$FE` | zero page |

The installer lowers BASIC's top of memory to `$9800`, so `FRE(0)` is
36863, 2 KB less than stock. The wedge uses VIC-X port 1 and DMA
descriptor 3 only; port 0 and descriptors 0-2 stay the program's.

A host installs it without the stub by writing `vxbasic.bin` at its load
address and copying the 12 bytes at `$C000` to `$0300-$030B`, after
BASIC's cold start. VICE does it with `-vicxbasic vxbasic.bin`, the
MiSTer core with the OSD's "VIC-X BASIC image" and "VIC-X BASIC: On"
(notes/v2-plan.md section 1.4); an MGL can load the image too
(`<file type="f" index="4" .../>`), which also makes it the remembered
image. It need not touch BASIC's pointers: the tokeniser runs before every
typed line (the `RUN` of an autostart too), and while BASIC's top is above
`$98FF` it lowers `$37/$38`, `$33/$34` and the KERNAL's `$0283/$0284` to
`$9800`. A lower top that a program sets itself (`POKE 56,128`) is kept.

## Things to know

- `VXON` first. Every other command gives `?VIC-X LOCKED ERROR` until then,
  or after something relocks VIC-X behind the wedge's back. Without VIC-X,
  `VXON` gives `?VIC-X NOT FOUND ERROR`. `VX(0)` is 1 when unlocked and
  never gives an error.
- `$` before hex digits is a constant: `VPOKE $20000,255`. After a letter
  it is still a string name (`A$`).
- As with every BASIC keyword, a variable name can't contain one: `PALE`
  is `PAL` + `E`.
- VIC-X keywords have no abbreviations, so the ROM's (`lI`, `pR`, `sP`)
  mean what they always did.
- `VMODE` also makes the VIC-II background transparent, so the layer shows
  behind the text.
- `VTEXT 80` and `VTEXT 40` switch VX80 (`vx80/`) between 80 and 40
  columns when it is loaded at `$9000`, else `?VX80 NOT FOUND ERROR`.
- Tokens `$CC-$EA` clash with other extensions (Simons' BASIC, Final
  Cartridge III), so don't load it alongside them.

## Tests

    python ../tests/run-basic.py [name ...]

runs `tests/basic/b*.bas` in the VICE fork. See the runner's docstring
for the `#` directives.
