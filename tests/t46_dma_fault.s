; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t46_dma_fault - the DMA fault bit and protected lists (CAP_BLIT bit 7;
; hdl/dma-fault-protected-lists.md).  From v1, where it is t37_dma_fault.
;
; IRQ_STAT bit 3 is set by a write to DMA_CMD while the engine is busy (the
; write is ignored), and by a protected list (DMA_CMD bits 2 and 3) at an
; entry whose destination space is not 1 (VRAM and registers): the list
; ends there and that entry is not run.  An entry of 32 zero bytes names C64
; RAM, so it ends a protected list.  IRQ_EN has bit 3 too.  Skipped (PASS
; with nothing checked) on a build whose CAP_BLIT lacks bit 7; the list
; checks also need bit 4.
;
; RUN: -vicx

.include "harness.inc"

; the list address at $2085C-$2085E
.macro LIST_AT addr
        VICX_P0_SET VICX_DMALIST, VICX_STEP_1
        lda #<(addr)
        sta VICX_P0_DATA
        lda #>(addr)
        sta VICX_P0_DATA
        lda #^(addr)
        sta VICX_P0_DATA
.endmacro

; Descriptor: op, flags, src (4), dst (4), w (2), h (2), ss (2), ds (2),
; fill, trans, next, then 11 bytes
.macro LD op, flags, src, dst, w, fill
        .byte op, flags
        .dword src, dst
        .word w, 0, 0, 0
        .byte fill, 0, $FF
        .res 11
.endmacro

LIST1   = $01000                ; VRAM, C64 RAM, VRAM, end
LIST2   = $01400                ; VRAM (with the IRQ flag), zeros, VRAM: no end
LIST3   = $01800                ; VRAM, registers, end
CRAM    = $C000                 ; the C64 RAM a list entry fills

.code
main:
        VICX_UNLOCK_SEQ

        lda VICX_CAP_BLIT
        and #VICX_BLIT_FAULT
        bne :+
        PASS
:
        VICX_P0_SET $00500, VICX_STEP_1
        lda #0
        P0_FILL 1024
        lda #$0F
        sta VICX_IRQ_STAT
        lda VICX_IRQ_STAT
        and #VICX_IRQ_FAULT
        EXPECT_A 0, 10                  ; clear to start with

        ; --- a start while the engine is busy
        DMA_DESC 0, VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, $02000, 60000, 0, 0, 0, $01, 0, VICX_DMA_NONE
        DMA_DESC 1, VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, $00700, 4, 0, 0, 0, $99, 0, VICX_DMA_NONE
        lda #0
        sta VICX_DMA_CMD
        lda #1
        sta VICX_DMA_CMD                ; ignored: busy
        lda VICX_IRQ_STAT
        and #VICX_IRQ_FAULT
        EXPECT_A VICX_IRQ_FAULT, 11     ; and a fault, at once
        DMA_WAIT
        PEEK_AT $00700
        EXPECT_A $00, 12                ; descriptor 1 did not run
        lda #VICX_IRQ_FAULT
        sta VICX_IRQ_STAT               ; writing 1 clears it
        lda VICX_IRQ_STAT
        and #VICX_IRQ_FAULT
        EXPECT_A 0, 13

        ; IRQ_EN bit 3 (interrupts are off: only the register)
        lda #VICX_IRQ_FAULT
        sta VICX_IRQ_EN
        EXPECT VICX_IRQ_EN, VICX_IRQ_FAULT, 14
        lda #0
        sta VICX_IRQ_EN

        lda VICX_CAP_BLIT
        and #VICX_BLIT_LIST
        bne :+
        PASS
:
        ; the lists, through port 0
        VICX_P0_SET LIST1, VICX_STEP_1
        ldx #0
:       lda list1,x
        sta VICX_P0_DATA
        inx
        cpx #list1_end - list1
        bne :-
        VICX_P0_SET LIST2, VICX_STEP_1
        ldx #0
:       lda list2,x
        sta VICX_P0_DATA
        inx
        cpx #list2_end - list2
        bne :-
        VICX_P0_SET LIST3, VICX_STEP_1
        ldx #0
:       lda list3,x
        sta VICX_P0_DATA
        inx
        cpx #list3_end - list3
        bne :-

        ; --- protected: the entry into C64 RAM ends the list
        lda #$AA
        sta CRAM
        LIST_AT LIST1
        lda #VICX_DMA_LIST | VICX_DMA_PROTECT
        sta VICX_DMA_CMD
        DMA_WAIT
        PEEK_AT $00500
        EXPECT_A $11, 20                ; the entry before it ran
        EXPECT CRAM, $AA, 21            ; it did not
        PEEK_AT $00520
        EXPECT_A $00, 22                ; nor the one after it
        lda VICX_IRQ_STAT
        and #VICX_IRQ_FAULT
        EXPECT_A VICX_IRQ_FAULT, 23
        lda #$0F
        sta VICX_IRQ_STAT

        ; --- the same list unprotected runs to its end, no fault
        lda #VICX_DMA_LIST
        sta VICX_DMA_CMD
        DMA_WAIT
        EXPECT CRAM, $22, 24
        PEEK_AT $00520
        EXPECT_A $33, 25
        lda VICX_IRQ_STAT
        and #VICX_IRQ_FAULT
        EXPECT_A 0, 26

        ; --- protected: an entry of zeros ends it (nothing ends this list
        ; otherwise); the entry before asked for the DMA-done bit
        lda #$0F
        sta VICX_IRQ_STAT
        LIST_AT LIST2
        lda #VICX_DMA_LIST | VICX_DMA_PROTECT
        sta VICX_DMA_CMD
        DMA_WAIT
        PEEK_AT $00540
        EXPECT_A $44, 27
        PEEK_AT $00560
        EXPECT_A $00, 28                ; the entry behind the zeros did not run
        lda VICX_IRQ_STAT
        and #VICX_IRQ_FAULT | VICX_IRQ_DMA
        EXPECT_A VICX_IRQ_FAULT | VICX_IRQ_DMA, 29
        lda #$0F
        sta VICX_IRQ_STAT

        ; --- protected, VRAM and registers only: to its end, no fault
        LIST_AT LIST3
        lda #VICX_DMA_LIST | VICX_DMA_PROTECT
        sta VICX_DMA_CMD
        DMA_WAIT
        PEEK_AT $00580
        EXPECT_A $66, 30
        PEEK_AT VICX_PALETTE + 4 * 32   ; entry 32's red, copied from $00580
        EXPECT_A $66, 31
        lda VICX_IRQ_STAT
        and #VICX_IRQ_FAULT
        EXPECT_A 0, 32
        PASS

list1:  LD VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, $00500, 8, $11
        LD VICX_DMA_FILL, VICX_DMA_DST_C64, 0, CRAM, 4, $22
        LD VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, $00520, 4, $33
        .byte $FF
        .res 31
list1_end:

list2:  LD VICX_DMA_FILL, VICX_DMA_DST_VRAM | VICX_DMA_IRQ, 0, $00540, 4, $44
        .res 32
        LD VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, $00560, 4, $55
list2_end:

list3:  LD VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, $00580, 4, $66
        LD VICX_DMA_COPY, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM, $00580, VICX_PALETTE + 4 * 32, 4, 0
        .byte $FF
        .res 31
list3_end:
