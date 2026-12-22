# Tools

Developer tools for VIC-X. Python 3; standard library only, except
`prep_art.py`, which needs Pillow, and the two video tools, which need
numpy and Pillow.

| Tool | What it does |
|------|--------------|
| `png2vicx.py` | PNG to VIC-X data: 8- or 4-bit bitmaps, 8x8 or 16x16 tiles with a map, sprite patterns, palettes and palette fade levels |
| `nanobanana.py` | generates a picture with Google's Nano Banana models (Gemini image API; key from `GEMINI_API_KEY`) |
| `prep_art.py` | turns the generated pictures into VIC-X-ready PNGs for the demos (needs Pillow) |
| `gen_art.py`  | draws procedural demo art (the bullets; the other pictures are fallbacks) |
| `gen_shooter.py` | draws the shooter demo's art (all but its four end enemies, which `prep_art.py` prepares): the level's ground from 32x32 blocks, clouds, sprites |
| `gen_logo.py` | draws the shooter demo's title, SKY RAXOR, as `demos/art/shooter_logo.png` (needs Pillow) |
| `gen_unlock.py` | draws the unlock demo's picture in palette indices, with its palette fades, logo reveal, sparks and tables |
| `lzpack.py`   | an LZ77 packer for data the demos unpack on the 6502 (LZ4-style tokens, 8 KB blocks) |
| `pngio.py`    | the PNG reader and writer both use |
| `gen_video.py` | renders the `video` demo's footage: a numpy raytracer (frames) and SID music on the bounce times (a register stream) (needs numpy and Pillow) |
| `vid2vicx.py` | a frame sequence and a SID register stream to a VIC-X video image: delta frames as DMA lists (needs numpy and Pillow) |

## png2vicx

    python png2vicx.py picture.png --mode bitmap8 -o out/picture --palbase 16 --colours 240 --fades 16
    python png2vicx.py level.png --mode tiles8 --tile 8 -o out/level --palbase 16 --colours 96
    python png2vicx.py hero.png --mode sprites4 --sprite 16x16 --bank 3 -o out/hero

- Pixels with alpha below 128 become colour 0, which VIC-X draws as
  transparent. Other colours go into palette entries from `--palbase`
  (8-bit modes) or into one palette bank (`--bank`, 4-bit modes). More
  colours than fit are reduced with a median cut, without dithering.
- Tiles: identical tiles, and tiles that are X/Y-flipped copies of others,
  are stored once; the map (2 bytes per entry) is padded to 32, 64, 128 or
  256 tiles each way. Tile 0 is the empty, transparent tile.
- Output: `.pix`, `.tiles` + `.map`, or `.spr`, plus `.pal` (4 bytes per
  palette entry used, to be copied to `$20000 + 4 * palbase`) and, with
  `--fades N`, `.fades` (N copies of the palette, black to full colour).

Run `python png2vicx.py --help` for all options. `../demos/build.py` shows
how the outputs are packed into an REU image and loaded with DMA.

## vid2vicx

    python gen_video.py frames/                       # frames/frame0000.png ..., frames/music.bin
    python vid2vicx.py frames/ frames/music.bin -o out/video --mode lores8 --disk-budget 790000 --preview out/p.png

With a second cut for NTSC machines (30 pictures a second, a stream of 60;
the player takes it on an NTSC machine, so pictures change every second
frame there too):

    python gen_video.py frames30/ --fps 30
    python vid2vicx.py frames/ frames/music.bin -o out/video --ntsc frames30/ frames30/music.bin

- Frames: `frame*.png`, 25 a second, any size. `lores8` scales them to
  160x100 (shown with double-width pixels and every line twice) with one
  240-colour palette for the clip (entries 16-255, no dithering, so still
  parts of the picture stay byte-identical); `bitmap2` makes 320x200 at 2
  bits a pixel (v2 X2), four shades with a 4x4 ordered dither. The top 8
  screen lines are kept black for the demo's text row.
- Each frame becomes a DMA list: 2D copies of the rectangles that changed
  (bands of 4 or 8 rows, runs merged where a gap costs less than a 32-byte
  descriptor, equal runs in following bands joined), fills for one-colour
  rectangles, then the copy from the decode buffer to the hidden display
  buffer. The converter runs every list in Python and checks that each frame
  comes out exactly.
- Music: a SID register stream, the 25 registers (`$D400`-`$D418`) once a
  PAL frame in 32-byte records, two per video frame (the format
  `sound/sidplay.py` renders tunes to; `gen_video.py` writes the clip's
  from the bounce times). The demo writes one record a PAL frame from an
  NMI; `sound/render_wav.py` plays a stream in VICE and records it.
- Output: `OUT.bin` (the XRAM image; its layout is in the script's
  docstring), `OUT.json` (sizes and how long 16 MB lasts), and with
  `--disk-budget` `OUT_disk.bin`: the most frames that still fit that many
  bytes once packed for the disk loader.
