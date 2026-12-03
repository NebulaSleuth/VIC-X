# Spec change: start fractions for the scaled copy

Status (2026-12-03): in `main` (`vicx.vhd`, CAP_BLIT generic bit 6, its
testbench and conformance test `t36_fraction`); in the VICE fork's `vicx`
(all 44 conformance runs pass, t36 included); in TRX64-VIC-X `c64vicx`
and its release 1.1.0 (`eth` and `wifi`); in the MiSTer core's `vicx`
(CAP_BLIT `$5F`, installed as `C64X_20261203.rbf`). The spec page is on
the website's branch `vicx-scaled-fraction`, not yet published. Not yet in
`v2` or the VICE fork's `vicx-v2`.

## Why

The scaled copy (operation 6, CAP_BLIT bit 2) maps destination row r to
source row (r * Y step) >> 8 and byte x to (x * X step) >> 8, so every copy
starts exactly on a source row and byte. A texture-mapped wall drawn as one
scaled copy per screen column needs to start part of the way into its first
texel; without that, the fraction is dropped in every column and horizontal
lines in the texture zig-zag from one column to the next.

## The change

| Where | What |
|-------|------|
| descriptor +28 | Y start fraction, 0-255 (256ths of a source row) |
| descriptor +29 | X start fraction, 0-255 (256ths of a source byte) |
| CAP_BLIT bit 6 | the build has them (`VICX_BLIT_FRACTION` = `$40`) |

With bit 6, destination row r of a scaled copy reads source row
(Y fraction + r * Y step) >> 8, and byte x of it reads source byte
(X fraction + x * X step) >> 8. With both bytes 0 this is the scaled copy
as before, so software that leaves +28 and +29 at 0 (as the reset leaves
the register space, and as every test and demo here does) sees no change.

The fractions are used by operation 6 only. Other operations ignore +28
and +29, and a build without bit 6 ignores them in operation 6 too.

Mirror and backwards (+1 bits 6, 7) are unchanged: r and x count from the
transfer's first row and byte as written, and the fractions apply to them
before anything else. Mirror then puts byte x at w - 1 - x; backwards runs
the same rows and bytes last first (the result differs from forwards only
where source and destination overlap). So a mirrored copy with a fraction
is exactly the unmirrored one, flipped.

Lists in VRAM: an entry is still 32 bytes; a build with bit 6 reads bytes
0-29 of it (0-27 before), and of a register-space descriptor likewise
(two clocks more per descriptor).

## Cost

Measured 2026-12-02, the MiSTer build (everything, `EXT_VRAM`) out of
context in Vivado 2026.2 on the XC7A50T at 77 MHz, against `main`:

| Build | LUTs | Flip-flops | Block RAM | DSP | Slack at 77 MHz |
|-------|------|------------|-----------|-----|-----------------|
| `main` (CAP_BLIT $1F) | 9,550 | 5,872 | 15 | 10 | +0.05 ns |
| with the fractions (CAP_BLIT $5F) | 9,634 | 5,890 | 15 | 10 | +0.17 ns |

About 80 LUTs and 18 flip-flops; the fraction is added to the step
products in the same clock (DM_SEEK), which met timing (the slack moves by
the usual run-to-run amount). Yosys (`synth_xc7.sh`) counts the `vicx`
block at 4,665 LUTs on `main`, 4,716 on this branch without bit 6 and
4,796 with it (+24 flip-flops); its other blocks, unchanged, moved by up to
130 LUTs between those runs.

## Why bit 6 and not bit 5

The `v2` branch (and the VICE fork's `vicx-v2`) already uses CAP_BLIT bit
5 for the pixel blitter (PIXCOPY and PIXFILL, operations 7 and 8), whose
mode and pixel offsets are at +28-+30. Bytes +28 and +29 can be shared:
like the remap table at +21-+23, each operation gives the bytes it uses
their meaning, and the fraction is for operation 6 alone. When `v2` takes
this change, its descriptor read (`DSC_LAST`) already reaches +30.

## Still to do elsewhere

- The website: merge `vicx-scaled-fraction` (the spec page).
- `v2`, and the VICE fork's `vicx-v2`: take this change (in VICE it
  conflicts in `vicx.h`, where CAP_BLIT gets bit 5 from v2 and bit 6 from
  here); a build without it skips `t36_fraction` as PASS.
