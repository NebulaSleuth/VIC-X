# VX80

An 80-column screen editor for VIC-X: BASIC's screen and line editing in
80 x 25 on VIC-X's text layer, so typing, `LIST`, `PRINT` and `INPUT` work
as they do on the 40-column screen. The design is
[notes/basic-extension.md](../notes/basic-extension.md) section 13.

## Build

    python build.py

needs ca65/ld65 (cc65; `VICX_CC65` names the directory). It writes:

| File | What it is |
|------|------------|
| `build/vx80.prg` | `LOAD"VX80",8` then `RUN`: installs, switches to 80 columns, prints `VX80 1.0`, does `NEW` |
| `build/vx80.bin` | VX80 as it sits in memory: load address `$9000`, then the code and data. After loading it, `SYS 36870` installs and `SYS 36864` switches to 80 columns |

## Using it

| | |
|---|---|
| `SYS 36864` | 80 columns (VX80 unlocks VIC-X if it has to) |
| `SYS 36867` | 40 columns |
| `SYS 36870` | install the hooks again, without switching |
| C= and F1 | swap 40 and 80 columns |

At 40 columns the KERNAL's own screen is back, cleared, and layer 0 and
CTRL are as they were before 80 columns. VIC-X stays unlocked, since a
program may be using it.

With VIC-X BASIC loaded too, `VTEXT 80` and `VTEXT 40` do the same as
the two `SYS` calls; without VX80 at `$9000` they stop with
`?VX80 NOT FOUND ERROR`. VIC-X BASIC finds VX80 by the bytes `VX80` after
its three `JMP`s (`$9009`).

On a C64 without VIC-X v2 the PRG prints `VX80 1.0: NEEDS VIC-X V2` and
stays at 40 columns; `SYS 36864` then does nothing.

## Memory

| Range | Use |
|-------|-----|
| `$9000-$97FF` | VX80: code, data and its variables (1,851 + 122 bytes) |
| VRAM `$1E000-$1E7CF` | the screen: 2,000 screen codes, 80 a row |
| VRAM `$1E7D0-$1EF9F` | the attributes, right behind them (so one DMA copy scrolls both) |
| VRAM `$1F000-$1FFFF` | the character set: the character ROM's two sets, copied at each switch to 80 columns |
| Layer 0 | a hires text layer over all of it |

The installer lowers BASIC's top of memory to `$9000`, which leaves
34,815 bytes. VIC-X BASIC sits just above, at `$9800` and `$C000`, so both
fit; install VX80 after VIC-X BASIC (VIC-X BASIC's installer writes the
vector VX80 uses to notice a RUN/STOP-RESTORE).

VX80 uses VIC-X port 1 and DMA descriptor 3, as VIC-X BASIC does; it puts
port 1 (and its offset) back after each call, so a program's port 1 is
safe across `PRINT`. Port 0 and descriptors 0-2 stay the program's.

## How it works

- **Hooks.** CHROUT (`$0326`) for the screen (device 3) and CHRIN
  (`$0324`) for the keyboard (device 0) while at 80 columns; everything
  else goes on to the KERNAL. The keyboard scan stays the KERNAL's;
  KEYLOG (`$028F`) watches for C= F1. IMAIN (`$0302`) notices, at the
  next READY, that RUN/STOP-RESTORE has put the KERNAL's vectors back, and
  returns to 40 columns.
- **The KERNAL's variables** keep their meaning: `$D3` column, `$D6`
  row, `$C7` reverse, `$D4` quote mode, `$D8` inserts, 646 colour. So
  `POS`, `TAB`, `SPC`, PLOT and `POKE 646` work.
- **Lines.** A line is one row of 80; there are no linked lines (BASIC
  lines are at most 80 characters). RETURN reads the row back from VRAM
  and converts it to PETSCII as the KERNAL does, with quote mode; on the
  row where `INPUT` printed its prompt, only what follows the prompt.
- **Editing.** The KERNAL's set: cursor keys, HOME, CLR, DEL, INST, RVS
  on and off, the 16 colour codes, lower and upper case (`$0E`/`$8E`, and
  C= SHIFT, which the layer follows through the case bit, `$D018` bit 1),
  quote and insert mode. DEL and INST move the rest of the row through
  port 1 with an offset (X7); scrolling and clearing are DMA copies and
  fills.
- **Colours.** Attribute bits 0-3 are the colour, palette entries 0-15.
  The cells' background is `$D021`'s colour, followed as it changes; the
  layer draws it (X4) over the VIC-II's screen, which CTRL bit 5 (X8) hides.
- **The cursor** is the text layer's, a blinking block, shown while VX80
  waits for a key.

It needs X1 (hires), X3 (text), X4 (opaque colour 0), X7 (port offsets)
and X8 (the VIC-II's screen hidden).

## Tests

`tests/run-basic.py b2` runs `tests/basic/b20-b25` in the VICE fork:
printing, wrapping, colour, reverse and scrolling (b20); `INPUT` with a
prompt, DEL, INST, and the switch to 40 columns and back (b21); a C64
without VIC-X (b22); `VTEXT` (b23, and b24 without VX80); C= F1 and
RUN/STOP-RESTORE (b25). The programs are typed through VX80's own line
editor. On a MiSTer, `tests/hw/run_mister.py vx80_check` runs
`tests/hw/vx80_check.s`, which prints and checks VRAM without typing.

VICE's keyboard buffer can't hold C= or RESTORE, so b25 enters both where
the KERNAL hands them on: C= F1 by calling the KEYLOG vector with the
scan's result set as SCNKEY leaves it, RUN/STOP-RESTORE by `SYS 65126`
(`$FE66`, where the NMI handler goes once it has seen STOP). The KERNAL's
own scan and NMI check are not part of the test.
