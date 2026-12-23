; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; k06_kawari_dma - Kawari's DMA on the VIC-X engine (notes/v3-plan.md
; section 8.5): fill (value from $D03C), copy forwards and backwards
; (port B's address to port A's, overlapping), C64 RAM to VMEM and back in
; CIA2's VIC bank (the address's bits 14-15 ignored), the IDX registers
; reading 0 when done, a second fill started at once behind the first (as
; the 80-column driver does), a copy into the overlay's palette, and
; $D019/$D01A bit 4: set at the end, raising $D019 bit 7 with $D01A bit 4,
; cleared by writing 1, and stock (reading 1) once relocked.
;
; RUN: -vicx -vicxfeat2 255 -vicxkawari

.include "harness.inc"

.macro SETA addr
        lda #<(addr)
        sta KW_A_LO
        lda #>(addr)
        sta KW_A_HI
.endmacro

.macro SETB addr
        lda #<(addr)
        sta KW_B_LO
        lda #>(addr)
        sta KW_B_HI
.endmacro

.macro LEN n
        lda #<(n)
        sta KW_IDX_A
        lda #>(n)
        sta KW_IDX_B
.endmacro

.macro WAITDONE
        .local w
w:      lda KW_IDX_B
        ora KW_IDX_A
        bne w
.endmacro

.macro PEEKV addr, value, code
        lda #0
        sta KW_FLAGS
        SETA addr
        EXPECT KW_A_VAL, value, code
        lda #KW_F_DMA
        sta KW_FLAGS
.endmacro

.code
main:
        KW_UNLOCK_SEQ
        lda #KW_IRQ_DMA                 ; DMA IRQ on (the CPU has I set)
        sta $D01A
        lda $D01A
        and #KW_IRQ_DMA
        EXPECT_A KW_IRQ_DMA, 2
        lda #$FF                        ; nothing pending
        sta $D019
        lda $D019
        and #$90
        EXPECT_A $00, 3

        ; the byte after the fill: VMEM is not cleared at power-on on hardware
        lda #0
        sta KW_FLAGS
        SETA $2100
        lda #0
        sta KW_A_VAL

        lda #KW_F_DMA
        sta KW_FLAGS
        ; fill $2000-$20FF with $AA
        SETA $2000
        SETB $00AA
        LEN $100
        lda #4
        sta KW_A_VAL
        WAITDONE
        PEEKV $2000, $AA, 4
        PEEKV $20FF, $AA, 5
        PEEKV $2100, $00, 6
        ; the end: $D019 bit 4 and bit 7
        lda $D019
        and #$90
        EXPECT_A $90, 7
        lda #KW_IRQ_DMA
        sta $D019
        lda $D019
        and #$90
        EXPECT_A $00, 8

        ; two fills back to back: $2100-$214F $11, then $2150-$219F $22
        SETA $2100
        SETB $0011
        LEN 80
        lda #4
        sta KW_A_VAL
        SETA $2150
        SETB $0022
        lda #80
        sta KW_IDX_A
        lda #4
        sta KW_A_VAL
        WAITDONE
        PEEKV $214F, $11, 9
        PEEKV $2150, $22, 10
        PEEKV $219F, $22, 11

        ; copy $2000-$2003 ($AA) to $2101, forwards: $2101-$2104 = $AA
        SETA $2101
        SETB $2000
        LEN 4
        lda #1
        sta KW_A_VAL
        WAITDONE
        PEEKV $2104, $AA, 12
        PEEKV $2105, $11, 13
        ; backwards, overlapping: $2100-$2104 to $2101-$2105
        SETA $2101
        SETB $2100
        LEN 5
        lda #2
        sta KW_A_VAL
        WAITDONE
        PEEKV $2101, $11, 14
        PEEKV $2105, $AA, 15

        ; C64 RAM to VMEM in the VIC bank: bank 1 ($4000), address $C123
        ; (bits 14-15 ignored) = $4123
        lda $DD00
        and #$FC
        ora #$02                        ; CIA2 PA bits 0-1 = 2: bank 1
        sta $DD00
        ldx #7
:       txa
        sta $4123,x
        dex
        bpl :-
        SETA $3000
        SETB $C123
        LEN 8
        lda #8
        sta KW_A_VAL
        WAITDONE
        PEEKV $3000, 0, 16
        PEEKV $3007, 7, 17
        ; and back, to $4200 (written as $0200)
        SETA $0200
        SETB $3000
        LEN 8
        lda #16
        sta KW_A_VAL
        WAITDONE
        lda $4207
        EXPECT_A 7, 18
        lda $4200
        EXPECT_A 0, 19
        lda $DD00
        ora #$03
        sta $DD00

        ; a copy into the overlay: VMEM $3000 (0, 1, 2, 3) to $40-$43
        lda #KW_F_DMA | KW_F_OVERLAY
        sta KW_FLAGS
        SETA KW_OV_PALETTE
        SETB $3000
        LEN 4
        lda #1
        sta KW_A_VAL
        WAITDONE
        lda #KW_F_OVERLAY
        sta KW_FLAGS
        SETA KW_OV_PALETTE + 2
        EXPECT KW_A_VAL, 2, 20
        SETA KW_OV_PALETTE + 3          ; the spare byte too
        EXPECT KW_A_VAL, 3, 21

        ; relocked: $D019/$D01A bit 4 are stock
        lda #KW_F_RELOCK
        sta KW_FLAGS
        lda $D01A
        and #KW_IRQ_DMA
        EXPECT_A KW_IRQ_DMA, 22
        lda $D019
        and #$90
        EXPECT_A $10, 23
        PASS
