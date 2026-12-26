# Candidates for the XC7A100T

Written 2026-12-26. Ideas to look at for the XC7A100T build, not decided and
not scheduled. No registers or feature numbers are allocated, and none has
been sized: there is no LUT, block RAM or timing figure for any of them yet.

All three come from Fungus's post of 2026-12-24 in the
[Lemon64 thread](https://www.lemon64.com/forum/viewtopic.php?p=1134277#p1134277),
which asked for hires graphics in several layers, sprites with blending,
variable size and scaling, 256-colour palettes, and a display list for each
layer. VIC-X has the layers, the palette and the sprite sizes, and hires
layers are X1 in the v3 plan. These three are missing.

"The v3 plan" is `notes/v3-plan.md` on `main` (`v2-plan.md` on the branch
`v2`). X9-X13 are its section 10, so far only on the branch
`v3-vic3-features`.

| Candidate | VIC-X today | Missing |
|-----------|-------------|---------|
| Display lists | Layer setup is latched each raster line; the CPU has to write it | Hardware that writes it from a list |
| Blending | Colour 0 is transparent; X12 combines palette indices | Mixing the colours themselves |
| Sprite scaling | Double width; scaled copy in the blitter | Scaling while a sprite is drawn |

## 1. Display lists

A list in VRAM for each layer, giving setup bytes to change at given raster
lines, so split screens, parallax bands and line scrolls need no raster
interrupt.

- **Today.** CTRL, the layer setup and the layer order are latched at the
  start of each raster line, so the CPU can already do all of this from an
  interrupt. The DMA engine also runs lists from VRAM and can write the
  register space, but nothing makes a list wait for a raster line.
- **Two ways to do it.** A small fetcher for each layer, or a "wait for line"
  entry in the DMA lists. The second reuses the engine, but the engine would
  then be busy for the whole frame and not free for the blitter.
- **To settle.** VRAM bandwidth for the fetches; what happens with the v2.1
  frame latch (CTRL bit 6), which holds the layer setup for the whole frame;
  whether the palette and the layer order can be in a list.

## 2. Blending

Translucent sprites and layers: the colour shown is a mix of the front pixel
and the one behind it.

- **Today.** A pixel is either opaque or transparent. X12 (layer combining)
  does OR, XOR or AND on the two palette indices, for a layer in front of the
  other layer or a sprite. With a suitably arranged palette that can look like
  a tint, but it is not a mix of colours, and a sprite in front is not
  combined.
- **What it needs.** Two palette lookups for each pixel instead of one, then
  arithmetic on R, G and B. Hires layers double the pixel rate.
- **To settle.** Which mixes (half and half, add and shadow may be enough);
  whether it is chosen per sprite and per layer; whether the VIC-II picture
  can be the one behind; one step only, as X12, or a chain. The sprite line
  buffer keeps one front and one behind index per pixel, so two overlapping
  sprites on the same side cannot be mixed with each other without a change
  there.

## 3. Sprite scaling

Sprites drawn larger or smaller than their pattern, by a step in each
direction.

- **Today.** Widths and heights of 8 to 64 pixels, and double width. The
  blitter's scaled copy (operation 6, 8.8 fixed-point steps) can make a scaled
  pattern in VRAM beforehand, which costs a copy for each new size.
- **What it needs.** An X step and a Y step for each sprite. Its table entry
  is 8 bytes with few bits free (+7 bits 4-7 are reserved, +6 bits 6-7 have no
  use in the spec), so the steps need a larger entry, a second table, or a few shared scale
  settings that an entry picks by number.
- **To settle.** How a scaled sprite counts towards the 640 sprite pixels a
  line. Shrinking reads more pattern than it draws, so the limit may have to
  count what is fetched too. Collisions should follow the pixels drawn.

## Order

Display lists first: the per-line latch they need is already there. Blending
and sprite scaling change the mixer and the sprite engine. Each needs an area
and timing trial on the XC7A100T before it gets a place in the v3 plan.
