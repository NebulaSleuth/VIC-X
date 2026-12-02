; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t36_fraction - the scaled copy's start fractions (CAP_BLIT bit 6):
; descriptor +28 (Y) and +29 (X), in 256ths of a source row or byte.
; Destination byte x of row r takes source byte (X fraction + x * X step)
; >> 8 of source row (Y fraction + r * Y step) >> 8, where x and r count
; from the transfer's first byte and row before mirror or backwards
; (mirror then puts byte x at w - 1 - x, as without fractions).  Skipped
; (PASS with nothing checked) on a build whose CAP_BLIT lacks bit 6.
;
; Source: VRAM $03000, 4 rows of 16 bytes, byte r * 16 + c = r * 16 + c.
;
; RUN: -vicx -reu -reusize 16384

.include "harness.inc"

.macro STEPS xstep, ystep             ; descriptor 0 +24-+27
        VICX_P0_SET VICX_DMADESC + 24, VICX_STEP_1
        lda #<(xstep)
        sta VICX_P0_DATA
        lda #>(xstep)
        sta VICX_P0_DATA
        lda #<(ystep)
        sta VICX_P0_DATA
        lda #>(ystep)
        sta VICX_P0_DATA
.endmacro

.macro FRACS yfrac, xfrac             ; descriptor 0 +28, +29
        VICX_P0_SET VICX_DMADESC + VICX_D_YFRAC, VICX_STEP_1
        lda #(yfrac)
        sta VICX_P0_DATA
        lda #(xfrac)
        sta VICX_P0_DATA
.endmacro

.code
main:
        VICX_UNLOCK_SEQ

        lda VICX_CAP_BLIT
        and #VICX_BLIT_FRACTION
        bne :+
        PASS
:
        VICX_P0_SET $00500, VICX_STEP_1
        lda #$EE
        P0_FILL 768
        VICX_P0_SET $03000, VICX_STEP_1
        ldx #0
:       txa
        sta VICX_P0_DATA
        inx
        cpx #64
        bne :-

        ; 1. X fraction 1/2, step 1/2, one row: source bytes 0 1 1 2 2 3 3 4
        ;    (0 0 1 1 2 2 3 3 without the fraction)
        DMA_DESC 0, VICX_DMA_SCALED, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM, $03000, $00500, 8, 0, 0, 0, 0, $FF, VICX_DMA_NONE
        STEPS $0080, 0
        FRACS 0, $80
        jsr go
        PEEK_AT $00500
        EXPECT_A 0, 10
        PEEK_AT $00501
        EXPECT_A 1, 11
        PEEK_AT $00502
        EXPECT_A 1, 12
        PEEK_AT $00507
        EXPECT_A 4, 13

        ; 2. Y fraction 1/2, step 1/2: source rows 0 1 1 2, destination stride 32
        DMA_DESC 0, VICX_DMA_SCALED, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM | VICX_DMA_2D, $03000, $00540, 2, 4, 16, 32, 0, $FF, VICX_DMA_NONE
        STEPS $0100, $0080
        FRACS $80, 0
        jsr go
        PEEK_AT $00540
        EXPECT_A 0, 20
        PEEK_AT $00560
        EXPECT_A 16, 21
        PEEK_AT $00581
        EXPECT_A 17, 22
        PEEK_AT $005A0
        EXPECT_A 32, 23

        ; 3. mirrored, X fraction 1/2, step 1/2: byte x takes source byte
        ;    0 1 1 2 and goes to 3 - x
        DMA_DESC 0, VICX_DMA_SCALED, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM | VICX_DMA_MIRROR, $03000, $00600, 4, 0, 0, 0, 0, $FF, VICX_DMA_NONE
        STEPS $0080, 0
        FRACS 0, $80
        jsr go
        PEEK_AT $00600
        EXPECT_A 2, 30
        PEEK_AT $00601
        EXPECT_A 1, 31
        PEEK_AT $00602
        EXPECT_A 1, 32
        PEEK_AT $00603
        EXPECT_A 0, 33

        ; 4. backwards, X fraction 3/4, step 3/4: the same bytes as forwards,
        ;    source 0 1 2 3 3 (0 0 1 2 3 without the fraction)
        DMA_DESC 0, VICX_DMA_SCALED, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM | VICX_DMA_BACKWARD, $03000, $00680, 5, 0, 0, 0, 0, $FF, VICX_DMA_NONE
        STEPS $00C0, 0
        FRACS 0, $C0
        jsr go
        PEEK_AT $00680
        EXPECT_A 0, 40
        PEEK_AT $00681
        EXPECT_A 1, 41
        PEEK_AT $00682
        EXPECT_A 2, 42
        PEEK_AT $00684
        EXPECT_A 3, 43

        ; 5. a plain copy with the fraction bytes still set: no effect
        DMA_DESC 0, VICX_DMA_COPY, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM, $03000, $00700, 4, 0, 0, 0, 0, $FF, VICX_DMA_NONE
        FRACS $80, $80
        jsr go
        PEEK_AT $00700
        EXPECT_A 0, 50
        PEEK_AT $00703
        EXPECT_A 3, 51
        PASS

go:     lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        rts
