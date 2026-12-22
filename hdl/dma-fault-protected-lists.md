# Spec change: the DMA fault bit and protected lists

Status (2026-12-14): in `main` (`vicx.vhd`, CAP_BLIT generic bit 7,
`tb_vicx_dma` and conformance test `t37_dma_fault`); in the VICE fork's
`vicx` (all 45 conformance runs pass, t37 included; the Windows build of
2026-12-14); in the cores for the Commodore 64 Ultimate, version 0.1.3
(TRX64-VIC-X, and the public package `c64vicx-0.1.3` of the
TRX64U-MultiCore fork: t37 passes on the board); in the MiSTer core
(C64_MiSTer `vicx`, C64X_20261214: t37 passes on the MiSTer). The spec
page on the website has the wording. On `v2` since the merge of `main` on
2026-12-21: in `vicx.vhd` beside the pixel blitter (a protected list's
check is made at the last descriptor byte the build reads), `tb_vicx_dma`
with and without bit 7 and with the pixel blitter, and the conformance
test as `t46_dma_fault` (v2's t37 is `t37_port_offset`). Not yet in the
VICE fork's `vicx-v2`, where t46 passes with nothing checked, nor in the
MiSTer core's `vicx-v2` (`CAP_BLIT => x"5F"` there; it needs `x"DF"`).
Written after a
game on the C64 Ultimate lost days to two failures that show nothing: a
start that the engine ignored, and a list that ran on past its end.

## Why

- A write to DMA_CMD while the engine is busy is ignored, and nothing says
  so. The transfer the program asked for never runs and the program carries
  on as if it had.
- A list in VRAM runs until an entry whose operation is `$FF`. If that
  entry is missing (the list was never written, or was built too short) the
  engine runs whatever follows as descriptors: up to 4,096 entries, which is
  the whole of VRAM. A picture read as descriptors holds copies into C64
  RAM, and one of them is enough to overwrite the running program. Seen on
  the board: all 64 KB moved by `$1902` bytes.

Neither can be made impossible without changing what v1 software does
today, so the first becomes visible and the second can be fenced in.

## The change

| Where | What |
|-------|------|
| IRQ_STAT `$D04A` bit 3 | DMA fault (`VICX_IRQ_FAULT` = `$08`) |
| IRQ_EN `$D049` bit 3 | enables an interrupt on it |
| DMA_CMD `$D05A` write, bit 3 | with bit 2: the list is protected (`VICX_DMA_PROTECT` = `$08`) |
| CAP_BLIT `$D05B` bit 7 | the build has both (`VICX_BLIT_FAULT` = `$80`) |

### Spec wording

In the register table:

> `$D049` IRQ_EN: Bit 0 sprite collision, 1 DMA done, 2 start of frame,
> 3 DMA fault.
>
> `$D05A` DMA_CMD: Write: bits 0-1 start that descriptor; bit 2 run a list
> in VRAM; bit 3, with bit 2, protect the list. Read: bit 7 busy.
>
> `$D05B` CAP_BLIT: ... 7 DMA fault bit and protected lists.

Under "DMA and blitter", after "Lists in VRAM":

> **A list's end.** A list ends at an entry whose operation is `$FF`. It
> also ends when 4,096 entries have run without one; the entries after
> that are not run.
>
> **DMA fault** (CAP_BLIT bit 7). IRQ_STAT bit 3 is set when the engine
> could not do what it was asked:
>
> - a write to DMA_CMD came while the engine was busy. The write is
>   ignored, as before; the bit is set at once.
> - a list ended because 4,096 entries had run.
> - a protected list ended at an entry it may not run.
>
> Like the other status bits it is set whether or not IRQ_EN enables it,
> stays set until 1 is written to it, and raises the interrupt while IRQ_EN
> bit 3 is set. For a list it is set when the list ends, together with bit
> 1 if a descriptor of the list asked for that. A descriptor that does
> nothing (a reserved operation or space, an operation the build lacks, a
> length of 0) is not a fault.
>
> **Protected lists** (CAP_BLIT bit 7). Writing DMA_CMD with bits 2 and 3
> set runs the list protected: it may write VRAM and the register space
> and nothing else. An entry whose destination space is not 1 (flags bits
> 2-3) ends the list, whatever its operation and length. That entry and
> the ones after it are not run, and the fault bit is set. The operation
> is looked at first, so `$FF` still ends the list without a fault.
>
> An entry of 32 zero bytes names C64 RAM as its destination, so a
> protected list that runs into memory that was never written stops at the
> first such entry instead of going on. A protected list can still read
> C64 RAM and XRAM.
>
> Bit 3 without bit 2 is reserved: write 0. On a build without CAP_BLIT
> bit 7, bit 3 is ignored and the list runs unprotected; IRQ_STAT and
> IRQ_EN bit 3 read 0 there.

Under "Address spaces and timing", in place of the last sentence:

> A write to DMA_CMD while the engine is busy is ignored (with CAP_BLIT
> bit 7 it sets the fault bit). Wait for busy to clear before relying on
> the destination.

In the include file:

    VICX_IRQ_FAULT   = $08          ; IRQ_EN / IRQ_STAT: DMA fault (CAP_BLIT bit 7)
    VICX_DMA_PROTECT = $08          ; DMA_CMD write, with VICX_DMA_LIST: writes VRAM and registers only
    VICX_BLIT_FAULT  = $80          ; CAP_BLIT: the fault bit and protected lists

### Use

A game starts its lists with `VICX_DMA_LIST | VICX_DMA_PROTECT` and, once
a frame or while debugging, looks at the fault bit:

        lda #VICX_DMA_LIST | VICX_DMA_PROTECT
        sta VICX_DMA_CMD
        ...
        lda VICX_IRQ_STAT
        and #VICX_IRQ_FAULT
        beq ok
        sta VICX_IRQ_STAT               ; clear it
        inc faults                      ; a start was lost, or a list ran off its end
    ok:

On a build without bit 7 the same code runs the list unprotected and
never counts a fault.

## What does not change

- Every v1 program runs as before: the new bits were reserved (written 0,
  read 0), and nothing is refused that ran before unless the program sets
  bit 3.
- The four descriptors in the register space and their chains are never
  protected. They are written by the program a byte at a time, not read
  from memory that may hold anything.
- A zero length still moves nothing and a reserved operation still does
  nothing: builds without an optional operation depend on that.
- The 4,096-entry limit is in every build with lists already; only the
  sentence in the spec and the fault bit are new.

## Choices made

- **A status bit, not a bit in DMA_CMD.** A bit read at `$D05A` would have
  to clear on read (a second side effect on the register every wait loop
  polls) or need its own way of clearing. IRQ_STAT has the sticky
  write-1-to-clear form already, and an interrupt for free.
- **"Destination must be space 1", not "destination must not be C64
  RAM".** XRAM is the game's assets; a stray entry that fills it is as
  hard to find as one that fills C64 RAM, and a game's lists draw into
  VRAM. The rule is also one comparison of two bits with a constant.
- **The entry is refused on its flags alone.** If the length or the
  operation were looked at first, an all-zero entry (length 0: nothing to
  do) would be skipped and the list would walk on through zeroed memory to
  whatever lies behind it.
- **Protection is asked for, not the default.** A v1 list may write C64
  RAM or XRAM on purpose.
- **One capability bit for both.** They are a few gates together and a
  program wants both or neither.

## Cost

On the C64 Ultimate (XC7A50T, the whole core, version 0.1.3 with CAP_BLIT
`$DF`): 29,672 LUTs and +0.111 ns worst setup slack (TRX64-VIC-X,
Ethernet), 29,409 LUTs and +0.112 ns (the public package, Ethernet). The
0.1.2 builds had 29,725 and 29,331 LUTs: the difference is inside what
two placements of one design differ by.

## Still to do

- `v2` and the VICE fork's `vicx-v2` (v2's Kawari front-end has its own
  "dropped while busy" case, which should set the same bit).
