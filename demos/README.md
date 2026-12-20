# VIC-X demos

Seven of the eight demos in the spec's demo plan, one for the wide window, a game, and an opener for a show reel (`unlock`). Each (but sixteen, which has no text, desktop, which shows its redraw rate, and unlock) shows its frame rate as
"FPS nn": how many times a second the demo draws (over its last 16 frames,
counted with VIC-X's frame counter): 50 on PAL when every frame is drawn,
25 when a frame's work takes longer than a frame.

| Demo | What it shows | Features |
|------|---------------|----------|
| `parallax` | Two 256-colour tile layers scrolling at different speeds behind a normal VIC-II score bar | tile layers, scrolling, mixing, CTRL bit 4 split per raster line |
| `bullets` | 128 sprites: a 32x32 ship and 127 bullets in four rotating spiral arms over a deep-space bitmap, with hit detection | sprite engine, collision groups and hit masks, DMA table updates, bitmap layer |
| `gallery` | 256-colour pictures streamed from XRAM, faded in and out | 8-bit bitmaps, double buffering, background DMA, palette fades |
| `bigworld` | A 320x3198 world (1 MB, six scenes from space to a molten core) scrolling up and down, one new row streamed in per frame, with music for each scene streamed from XRAM | XRAM, a 256-row VRAM ring with a wrapping bitmap base, row DMA, XRAM windows (scene table, 312 KB of SID music), REU DMA (captions) |
| `wide` | The parallax world switching every 5 seconds between the 320x200 window and the whole visible frame; in full-frame mode the text bar moves to the top of the frame | wide window, edges latched per line and per frame, scroll offsets that keep the scene still, a sprite-engine text bar, layer order |
| `sixteen` | A plain C64 multicolour bitmap, alternating between the stock palette and 16 colours picked for the picture | VIC-II colour remap (CTRL bit 3) |
| `blitter` | One scene per optional blitter operation, read from CAP_BLIT: so far expand (a sine scroller of 16x16 letters stamped over a picture with masked expand, and a scrolling text panel, a colour per line, with expand) remap (the picture dimmed to greys through a 256-byte table, with a spotlight in full colour moving over it) scaled copy (one 32x32 ship drawn at any size: a big one zooming and turning like a card, six small ones in orbit sized by depth) and direction (a box panning over the picture that scrolls over itself with the backwards bit, its mirror image, and a rippling reflection drawn upside down through a negative stride), and lists in VRAM (four snakes of 48 balls: one fill and 192 masked copies a frame from one list, started by one DMA_CMD write; the lists sit below a 184-row playfield, hidden by a raster-IRQ split); scenes the build lacks say NOT IN THIS BUILD; a one-minute soundtrack streamed from XRAM plays throughout | blitter expand, masked expand, remap, scaled copy, mirror and backwards, lists in VRAM, signed strides, CAP_BLIT, double-buffered 8-bit bitmap, fonts built from the character ROM at one bit per pixel in XRAM, XRAM windows (96 KB of SID music) |
| `shooter` | Sky Raxor, a vertical shooter in four levels that fills the whole visible frame, for one player or two at once (joysticks in ports 2 and 1): waves of enemies on scripted paths that aim their bullets at the ships, explosions, scores, extra ships and an end-of-level enemy, over ground that scrolls to a metal deck under clouds that move faster; a menu on a framed panel over a demo that plays itself; joysticks or the keyboard; up to 79 sprites at 50 frames a second on the 1 MHz CPU | two scrolling tile layers (8-bit 16x16 tiles; 4-bit 8x8 tiles in a palette bank), wide window, sprite engine (8 to 64 pixels, flips, double width), the collision list with groups and hit masks, DMA table updates, all text as 2D DMA blits from a font in VRAM, a level's ground and script from XRAM by DMA |
| `unlock` | The opener: a stock C64's READY screen, where a short BASIC program types itself in (three POKEs to `$D06F`) and RUNs; then the blue fades to black through the palette, a 256-colour synthwave picture fades in behind the listing and breaks out of the border into the whole frame, 112 sparks burst out of the sun, the chip lists what its capability registers report, and the VIC-X logo, hidden in the picture all along, appears through the palette; about 25 seconds with music, SPACE plays it again. Without VIC-X (or an REU) RUN ends in a BASIC-style error | VIC-II colour remap, palette fades and cycling (the grid moves by palette alone), wide window growing frame by frame, 8-bit bitmap, sprite engine with 2D DMA table updates, VRAM-to-VRAM DMA (spark sizes), ID/VERSION/CAP registers, XRAM music stream |
| `desktop` | A GEOS-style desktop: icons, menus, overlapping windows (notes that type themselves, a photo, the palette, an About box) dragged with a mouse or joystick | a double-buffered 8-bit bitmap redrawn by 2D DMA copies and fills from XRAM (only what changed), VIC-II text in front, sprite pointer, XRAM window (the CPU writes text into the pictures), palette rotation |
| `video` | 48 seconds of full-motion video with sound, looping: nine glossy balls bouncing on a checkerboard at sunset, filmed from six camera angles, each bounce playing a note (ball i bounces 24 + i times a loop, so the row drifts through waves and lands in step at the loop point); 160x100 in 256 colours at 25 frames a second on PAL and 30 on NTSC, with the frame number | 8-bit bitmap with double-width pixels, lines doubled by 2D DMA, double buffering, delta frames as DMA lists in VRAM (one DMA_CMD write a frame), XRAM windows (the frame index; SID music as a register stream, written from an NMI), X8 no badlines where the build has it, a 16 MB REU |

## Artwork

The landscapes, the ship, the space backdrop, the gallery pictures, the six
Big world scenes and the lighthouse were generated with Google's Nano Banana Pro (`gemini-3-pro-image`) by
`../tools/nanobanana.py`; the originals are in `art/raw/`.
`../tools/prep_art.py` (needs Pillow) turns them into `art/*.png`:

- landscapes are scaled to 512x200, made seamless by appending a mirrored
  copy (the converter stores the mirrored tiles as flipped copies), reduced
  to 96 colours without dithering, and the sky gradient flattened per row,
  so the back layer needs 275 tiles and the front 742 (the limit is 1024)
- the foreground and the ship were drawn on magenta, which becomes
  transparent
- the space backdrop (192 colours) and the gallery pictures (240 colours)
  are dithered

`art/*.png` are committed, so building needs neither the API nor Pillow.
To change a picture, replace it in `art/raw/` (or generate a new one with
`nanobanana.py "prompt" art/raw/name.jpg --aspect 16:9`, with
`GEMINI_API_KEY` set) and build with `--prep`. The bullets are still drawn
by `../tools/gen_art.py`, and the desktop (wallpaper, icons, window
frames, menus, pointer) by `../tools/gen_desktop.py`; its photo is the
castle picture again, as `art/desktop_photo.png` (160x100, 160 colours).
Almost everything in `shooter` (four levels' ground, the clouds, the ships,
the enemies, explosions and bullets) is drawn by `../tools/gen_shooter.py`
at build time, from shapes and noise with fixed seeds; its text is the
character ROM's. The exception is each level's end enemy (a hornet, a sea
creature, a scarab, a horned skull): four Nano Banana pictures
(`art/raw/shooter_boss1-4.jpg`, generated with `gemini-3.1-flash-image`
from text prompts asking for an original design on a green background),
which `prep_art.py` cuts out, shrinks to 128x64, halves (the demo mirrors
the left half) and reduces to 24 colours as `art/shooter_boss1-4.png`.
Its title, SKY RAXOR, is `art/shooter_logo.png`, drawn by
`../tools/gen_logo.py` (needs Pillow; run it again after changing it):
128x64 in 15 colours, which the menu shows as two 4-bit 64x64 sprites.
`unlock`'s picture is drawn by `../tools/gen_unlock.py` straight into
palette indices, laid out so that the palette can animate it (the floor's
grid lines are palette phases; the logo's entries start as the sky's
colours); it writes `build/unlock_preview.png` to look at.

Everything goes through `../tools/png2vicx.py`, the same converter you
would use for your own PNGs.
Each demo is a PRG plus an REU image holding its data, since XRAM is the
REU's memory.

## Building

Needs Python 3 and cc65 (set `VICX_CC65` if `ca65`/`ld65` are not in the
default place):

    python build.py                 # everything, into build/
    python build.py gallery         # one demo
    python build.py --check         # also take a headless screenshot of each
    python build.py --prep          # first remake art/*.png from art/raw/
    python build.py --check --ntsc  # screenshots on an NTSC machine

## Disk images: the demos load themselves

`build.py` also makes a disk image per demo, with the demo first (so it
autostarts) and its data file: a D64 (1541) when it fits, a D81 (1581) for
`gallery` and `bigworld`. The data is packed in 8 KB blocks
(`../tools/lzpack.py`); the demo reads it from the drive it was loaded from,
unpacks each block and DMAs it into XRAM, with a progress bar. That works on
any machine with VIC-X and an REU of 2 MB or more: VICE, a MiSTer or an
Ultimate, from a real drive or a disk image. If XRAM already holds the
demo's data (an REU image loaded with it, or an earlier run), it starts at
once.

On a 1541 or 1581 (true drive emulation in VICE, the MiSTer's drives 8 and
9, a real drive) the demos use their own fast loader (`lib/fastload.inc`):
drive code that reads the file's sectors and sends each byte two bits at a
time over CLK and DATA. On anything else (1571, SD2IEC, VICE's virtual
drive) they load through the KERNAL, at about 380 bytes a second. The D64s
are written by `../tools/d64write.py`, with the data file's sectors spaced
for the fast loader (about 122 ms apart); in a D64 written with the
standard interleave the fast loader still works, at half the speed.

| Demo | Disk | Packed data | Fast loader (VICE) | KERNAL |
|------|------|-------------|--------------------|--------|
| `sixteen` | D64 | 14 KB | 10 s | about 40 s |
| `desktop` | D64 | 20 KB | 16 s | about 1 minute |
| `unlock` | D64 | 24 KB | 19 s | about 1 minute |
| `parallax` | D64 | 44 KB | 29 s | about 2 minutes |
| `wide` | D64 | 52 KB | 34 s | about 2.5 minutes |
| `bullets` | D64 | 59 KB | 37 s | about 2.5 minutes |
| `shooter` | D64 | 124 KB | not measured | about 5.5 minutes |
| `gallery` | D81 | 265 KB | 93 s | about 12 minutes |
| `bigworld` | D81 | 511 KB | about 3.5 minutes | about 23 minutes |
| `video` | D81 | 767 KB (the first 11.2 s of the clip) | about 5 minutes | about 35 minutes (estimated) |

The times are from the demo starting to it running, including unpacking
(1 MB for `bigworld`). `../tests/fastload_check.py` runs a demo from its
disk image in headless VICE and checks what lands in XRAM against its REU
image.

Fast-load cartridges are no way round this: they use the `$DE00-$DFFF` I/O
area, where the REU (that is, XRAM) lives, and most of them only speed up a
1541, not the 1581 that `gallery` and `bigworld` need.

### On a MiSTer: one menu entry per demo

`build.py` also writes `build/<demo>.mgl`, a MiSTer launcher that loads the
C64X core, then `<demo>.reu` into the REU and `<demo>.prg`; the demo finds
its data in XRAM and starts at once. Copy the demo files to
`games/C64X/vicx-demos/` and the `.mgl` files to a folder whose name starts
with `_` (for example `/media/fat/_VIC-X/`): each demo is then one entry in
the MiSTer's main menu.

### On an Ultimate (U64, C64 Ultimate): the demo loads its REU image from USB

On an Ultimate the demo loads `<demo>.reu` itself through the Ultimate
Command Interface (`lib/uci.inc`), straight into the REU: 2 MB in about
0.2 seconds instead of minutes.

1. Copy `build/<demo>.reu` to a USB stick, in the same folder as the demo
   (`build/<demo>.prg`, or its `.d64`/`.d81`).
2. In the Ultimate menu, under C64 and Cartridge Settings, turn the RAM
   Expansion Unit on with an REU Size of 2 MB or more, and set Command
   Interface to Enabled.
3. Run the demo from the file browser.

The demo looks for `<demo>.reu` in the Ultimate's current DOS directory,
then in its home directory. If UCI is off, the file is in neither, or the
load is incomplete, it falls back to loading `<demo>.dat` with the KERNAL.
`tests/hw/run_uci_loader.py` checks both cases on a networked Ultimate
(passed on an Ultimate 64 Elite, firmware 3.15a). Not yet checked: that
the current DOS directory follows the file browser when a program is
started from it (the remote test sets it with CHANGE_DIR).

Without UCI, the file browser's "Load into REU" on `<demo>.reu` does the
same by hand, and REU Preload does it on every power-on; the demo then
finds its signature at `$1FFFF0` and starts at once.

    D:/Repos/vice-vicx/vice/build-ucrt64/src/x64sc.exe -directory D:/Repos/vice-vicx/vice/data -vicx -reu -reusize 2048 -autostart D:/Repos/VIC-X/demos/build/parallax.d64

## Running

In the GTK build of the VICE fork, from an MSYS2 UCRT64 shell (any folder):

    D:/Repos/vice-vicx/vice/build-ucrt64/src/x64sc.exe -directory D:/Repos/vice-vicx/vice/data -vicx -reu -reusize 2048 -reuimage D:/Repos/VIC-X/demos/build/parallax.reu -autostartprgmode 1 -autostart D:/Repos/VIC-X/demos/build/parallax.prg

Replace both `parallax` with any other demo's name. This loads the data
instantly from the REU image, without the disk. Add `-ntsc` for an NTSC
C64 (about 60 Hz): on a 60 Hz monitor that scrolls more smoothly than PAL's
50 Hz, which VICE has to show unevenly. The readout then shows 60
when every frame is drawn, and 30 where a step takes two frames.

- `-directory` points VICE at its ROMs and keymaps; a build run from its
  build tree does not find them otherwise ("Default keymap not found").
- Use full paths: a relative `-reuimage` path that does not exist is
  reported as "not valid for option `-reuimage`".
- `-autostartprgmode 1` puts the PRG straight into memory; without it VICE
  loads it through an emulated disk drive, which takes a while. Without `-vicx`, or without
the REU, a demo says what is missing and stops.

## Notes

- The gallery keeps its colours in palette entries 16-255. In VICE, layer
  pixels that use entries 0-15 show the stock VIC-II colours unless CTRL
  bit 3 is on (a limitation of the model's 8-bit line buffer; see `VICX.md`
  in the fork).
- `sixteen` alternates whole frames rather than splitting the screen, since
  VICE applies palette changes once per frame. Its stock version is converted
  to the colours VICE 3.10 shows by default, which are not those of every
  real C64 or palette setting.
- `bigworld`'s music is 312 KB of SID register frames in XRAM (25
  registers a frame, padded to 32 bytes so a frame never crosses an 8 KB
  page): six sections, one for each scene, composed by hand in
  `music/world*.mus` for the TimeWarrior project's SID player and its
  instrument bank (`music/instruments.txt`, `../tools/sound/musfmt.py`).
  `../tools/sound/sidplay.py`, that player in Python, turns each into its
  frames; it matches the 6502 player register for register (checked on
  TimeWarrior's tunes in VICE). Each frame the demo points XRAM window 1
  at the frame's page and copies 25 bytes to the SID; a new scene's section
  starts at the next bar line. On NTSC it plays 20% fast.
  `../tools/sound/render_wav.py` records a stream in VICE, to listen to.
- `blitter`'s soundtrack (`music/blitter.mus`, 32 bars in A minor at
  125 BPM: bouncing octave bass, drums with chord arpeggios between the
  hits, three leads) is rendered the same way to 96 KB and loops. A raster
  IRQ at line 234 plays a frame, so the music keeps time when a scene drops
  to 25 fps; the same IRQ makes the lists scene's split, writing VICX_CTRL
  first so the write lands before line 235.
- `desktop`: move the pointer with a 1351 mouse in either port (on the
  MiSTer, set Pot 1/2 or Pot 3/4 to Mouse; until the mouse moves, the demo
  reads both ports in turn) or a joystick in port 2; the left button or
  fire clicks. Double-click an icon to open its window (Trash closes them
  all), drag a window by its title bar, click the box at the left of the
  title to close it, click a window to bring it to the front, click a menu
  title and then an item (View changes the wallpaper). An Amiga mouse does
  not work: it needs a 1351 adapter. A test build
  (`VICX_DEMO_DEFS=DESK_TEST python build.py desktop`) plays a script that
  does all of this, for checking it in headless VICE. The desktop, the
  windows and the menus are pictures in XRAM; a change marks a rectangle
  dirty, and each frame the hidden buffer's dirty rectangle is redrawn
  (desktop, then the windows from the back, clipped) and shown at the next
  frame, so nothing half-drawn is ever seen. On a MiSTer core from before 2026-11-17, DMA during the display
  made the bitmap layer miss fetches (black lines); build with
  `VICX_DEMO_DEFS=BORDER_BLIT` for such a core, and the blitter only runs
  while the beam is outside the display window. Where the front window
  covers the dirty rectangle, nothing under it is drawn. The menu bar shows the redraw rate
  ("50 fps" when every redraw is shown the next frame,
  "--" while nothing changes). The buttons and the mouse are
  read while the CPU waits for the frame or the blitter, so short clicks
  count and the 1351's 6-bit counters do not wrap between reads; two mouse
  counts move the pointer one pixel. Its program is longer than the others, so it moves the loader's
  buffer (`LD_IN`) up to `$3800`; `lib/demo.inc` stops the link if a
  program reaches `LD_IN`. `tests/fastload_check.py` reports XRAM
  differences for it, because the demo writes its text into XRAM after
  loading; stopped at `ld_done`, XRAM matches `desktop.reu`.
- `video`: the clip is made at build time: `../tools/gen_video.py` renders
  1200 frames (320x200, a small numpy raytracer, about 25 s) and the
  music (SID notes on the balls' bounce times over a bass line), and
  `../tools/vid2vicx.py` converts them (`VICX_VIDEO_MODE=bitmap2` builds the
  320x200 2-bit version instead; it plays with the same program, but four
  shades looked worse than 160x100 in 256 colours). Each frame is a DMA list
  in XRAM: the CPU reads the frame's entry in an index through window 1,
  has one descriptor copy the list into VRAM, and starts it with one
  DMA_CMD write. The list copies the rectangles that changed since the frame
  before into a 160x100 decode buffer (fills where one is a single colour),
  then copies the decode buffer into the hidden display buffer twice, to
  the even and the odd lines. The buffers flip at the first frame boundary
  after the list is done and the music has reached the frame. The music is
  played on the SID's own voices, made by `../tools/gen_video.py` from the
  same bounce times as the pictures: voices 1 and 2 play the bounces (a
  note per ball from the A minor pentatonic scale, a frame of pulse for the
  strike then triangle; a note sounds for at least four frames before its
  voice is taken), and voice 3 a bass line: a broken chord in sawtooth
  eighths (root, fifth, octave, tenth and back) over A minor, F, C and G,
  two seconds each (`gen_video.py --bass` picks one of five styles; this
  one, `arp`, is the default). Where three or more balls land at once
  (always on a chord change) voices 1 and 2 play a C where one lands, else
  the lowest, and the highest, and the bass holds its root for half a
  second under them: the nine-ball hit at the loop point is A, C and E,
  an A minor chord. 234 of the loop's 252 bounces are heard. Before every
  note its voice is off for two frames with ADSR 0 (the hard restart C64
  music players use: without it the SID can hold an attack back by up to
  33 ms), and so are all three before the loop point, or the notes there
  would not start again. It is a register stream: the
  25 SID registers once a frame, written by a CIA 2 NMI from XRAM window
  0, two stream frames per video frame. The pictures are timed by the
  music, so they cannot drift apart. The image holds two cuts of the
  clip, each rendered for its own rate: for PAL 25 pictures a second and a
  stream of 50 (the timer at 19656 cycles, one PAL frame), and after it
  for NTSC 30 pictures a second and a stream of 60 (17095 cycles, one NTSC
  frame; its SID frequencies are worked out for the NTSC clock). The first
  header names the page of the second, and the player takes that one on an
  NTSC machine, so a picture lasts two frames on both and the readout
  shows 25 or 30. The timer starts on raster line 100, away from line
  251 where the player asks how far the music is. With the first cut
  alone (the disk's, or an older image) an NTSC machine plays it at 25 a
  second with the timer at 20436 cycles, and pictures last two or three
  frames (the readout shows 24 or 25). Plain voices
  sound the same on a 6581, an 8580, VICE and the C64U's emulated SID.
  (An earlier version played the soundtrack as 8-bit samples through
  `$D418`; the levels that trick depends on differ between SIDs, and on the
  C64U it was static.) Where the build has X8, CTRL bit 5 turns the
  VIC-II's badlines off from line 59 to 251, which gives the CPU and the
  DMA engine those cycles.

  Bandwidth (lores8, the 48-second clip): 4691 bytes a frame on average in
  XRAM (3549 bytes of pixels and 36 descriptors of 32 bytes; a whole frame
  is 16000), 117 KB a second of pictures and 1.6 KB of music, 5.5 MB in
  all, so 16 MB holds about 140 seconds. The NTSC cut is 1440 frames of
  4619 bytes on average, 6.5 MB; the two together fill 11.9 MB of the 16. The DMA moves about 38 KB a frame
  (the list twice, the changed pixels, and 32000 bytes doubling the
  picture): 4700 cycles at VICE's 8 bytes a cycle, 12% of a video frame
  (24% of a PAL frame). CPU: the NMI about 390 cycles a PAL frame (2%);
  the player itself about 1200 cycles a video frame (3%), counted from the
  code, mostly writing descriptor 0 and printing the frame number. The
  demo needs DMA lists in VRAM (CAP_BLIT bit 4) and a 16 MB REU
  (`-reusize 16384`; on a MiSTer or an Ultimate, REU size 16 MB).

  The disk: 5.5 MB of data does not fit a floppy. The D81 holds the first
  280 frames (11.2 s, 1.3 MB unpacked, 767 KB packed: the disk is full),
  of the first cut, which loop with their own music (an NTSC machine
  plays them at 25 a second); the fast loader takes about 5 minutes
  for them in VICE. On an Ultimate the demo loads the whole `video.reu`
  (16 MB) from USB instead, and the MiSTer launcher (`video.mgl`) preloads
  it. A disk load writes the same signature as the whole image, so XRAM
  that holds either is played as it is.
- `shooter` (Sky Raxor): the demo plays itself behind a menu on a framed
  panel under the title;
  either joystick moves the cursor and fire chooses 1 PLAYER or 2 PLAYER;
  on LEVEL left and right set the level a game starts at, and on VOLUME
  the SID's volume, 0 to 9. The demo shows the chosen level when it
  changes, and moves on to the next level every half minute; it is silent.
  One player uses
  the joystick in port 2, or the keys W A S D or the cursor keys, and
  space; in the menu the keys 1 and 2 start a game at once. With two, both
  ships fly at once, the second (red wings) on the joystick in port 1 or
  I J K L and return, each with its own score and ships; the enemies aim
  at one ship each. The keys work in the menu too. (The keyboard's rows
  are port 1's lines: the demo reads them once with no column chosen and
  leaves out of the keys what that joystick holds low.) Five ships each, one more at every
  10,000 points and for each level cleared; a lost ship takes the enemies and bullets in the window
  with it; when no ship is left, GAME OVER and the menu again. There are
  four levels (islands, ice, desert, lava), each a ground map 4096 pixels
  long at one pixel a frame (about 80 seconds) ending with a large enemy
  on a metal deck; after the fourth the first comes again. They get
  harder: `SHOOTER_LEVELS` in `build.py` gives each level the share of
  the full wave script that arrives (45%, 70%, all of it, 110%), the fire
  rates and the last enemy's hit points; `shooter_paths` holds the paths
  (each a list of straight pieces) and `shooter_waves` the script (what
  arrives when, where and on which path). A level's ground (tiles, map,
  colours) and script are copied from XRAM when it starts. The frame is
  384x272 on PAL and 384x224 on NTSC. Sprite entries are fixed by kind
  (text 0-6, explosions, 28 enemy bullets, the two ships, 6 shots each,
  20 enemies, the large enemy as one 64x64 pattern and its mirror image),
  so an entry number in the collision list says what was hit and whose
  shot it was; nothing is compared in software. All text is blitted from
  a font of 64 glyphs made from the character ROM at the start: a score
  digit that changes is one 8x8 blit, the menu's lines are the same
  sprites at double width. The menu's panel (192x128) is six 64x64
  sprites, two patterns and their mirror images, in the last text entry
  and the five after it, so it is in front of every object; the five
  explosions those entries belong to are drawn, while the menu shows, in
  entries the demo does not use (the second ship's and four of its
  shots').
  CPU time, from a test build that ends the run with the highest raster
  line a frame's work ended on (`VICX_DEMO_DEFS=SHOOT_LOAD`, x64sc
  `-debugcart`; `SHOOT_LOAD=3` for a demo that never fires,
  `SHOOT_LEVEL=n` to start at level n): with the demo playing all four
  levels the busiest frame ends on line 300 of 312 on PAL (96% of a
  frame) with no frame lost, and on line 256 of 263 on NTSC (97%), where
  9 frames are lost over the four levels (the four or so frames a level
  takes to load are not counted). The time goes to the
  objects, about 300 cycles for each one that moves (two 24-bit
  additions, the window test, the bytes into the sprite table; 250 for a
  bullet), and to the table's DMA transfer, which halts the CPU for a
  cycle a byte (632). A second player adds a ship and its shots; that is
  not measured. `SHOOT_SCRIPT` plays a scripted joystick in port 2
  (`=2` chooses two players, `=3` turns the volume down), for checking the menu and
  the hand-played path in headless VICE.
  A build of VIC-X with fewer than 80 sprite entries gets a message from
  the normal demo; `VICX_DEMO_DEFS=SPR64` assembles it for 64 entries (5
  explosions, 19 enemy bullets, 4 shots a ship). In VICE as an NTSC
  machine, that build's busiest frame ends on line 238 of 263, and one
  frame is lost over the four levels. In the `SHOOT_LOAD` build `load_ovf` counts
  the frames in which a line dropped sprites, to read from RAM on a
  board. On a C64 Ultimate (TRX64 core with VIC-X v1: 64 entries, 16
  sprites a line, 60 Hz) the SPR64 build lost no frame and overflowed no
  line: the demo through levels three and four ended its busiest frame
  on line 224 of 263 (85%), and six minutes of the menu, the first two
  levels and one-player games on line 202 (the build of 2026-11-30,
  before the menu's panel and the keyboard). Two players and the keyboard
  have not been tried there. With the full NTSC window
  (384x224) on the core of 2026-12-03, four minutes of the demo through
  levels one, two and the start of three lost no frame and ended its
  busiest frame on line 210 of 263; at 50 Hz on the same core the busiest
  frame ended on line 308 of 312. The NTSC window reaches the frame's last line (12
  lines below the 200); cores from before 2026-12-03 published no collision
  list for such a window, and on those nothing collides at 60 Hz.
- `unlock` has its own start-up (`DEMO_OWN_START` in `lib/demo.inc`): it
  checks for VIC-X itself (clearing `$D000/$D001` first, which a locked
  chip mirrors at `$D040/$D041`), loads its data only where there is
  VIC-X, and relocks the chip, so the stock screen is a stock screen; the
  program's RUN unlocks it again. Its music (`music/unlock.mus`, 8 bars in
  E minor at 125 BPM, played once) keeps time with the picture: bar 2, at
  frame 96, is the sparks; bar 6 the logo. The window grows over 48 frames:
  top and bottom are latched a frame after left and right, so each frame's
  bitmap base uses the top written the frame before. As many sparks as the
  CPU can move in a frame with everything else (112 on PAL, 96 on NTSC);
  their sizes change and they thin out by DMA into 8 shared pattern slots,
  not by touching each spark. Test builds: `VICX_DEMO_DEFS=UNLOCK_TIMING`
  shows, at the bottom right, how many frames' work ran into the next frame
  (none, in VICE, PAL or NTSC) and the latest line any frame's work ended
  on, with the first eight late frames' numbers on the left;
  `UNLOCK_REPLAY` plays it again without waiting for SPACE.
- Not built: "Nothing breaks" (needs well-known games and demos;
  `tests/stock-compat.py` covers VICE's own VIC-II test programs meanwhile).
