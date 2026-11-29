; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t36_caps2 - v2 capability reporting: CAP_FEAT bit 7, CAP_FEAT2, STATUS2,
; the v2 registers' reset values, read-only registers, the registers still
; reserved, and the v2 addresses while locked.
;
; Values in the VICE model: CAP_FEAT2 $FF (X1 hires layers, X2 2-bit bitmaps, X3 text
; layers, X4 opaque colour 0, X5 pixel blitter, X6 maths unit, X7 port offsets and X8
; no badlines), CAP_FEAT bits 5-6 clear (bit 5
; reserved, no Kawari front-end), STATUS2 $00.
;
; RUN: -vicx

.include "harness.inc"

.code
main:
        VICX_UNLOCK_SEQ

        ; CAP_FEAT bit 7: CAP_FEAT2 is valid; bit 5 (reserved) and bit 6 clear
        lda VICX_CAP_FEAT
        and #VICX_FEAT_FEAT2
        EXPECT_A VICX_FEAT_FEAT2, 2
        lda VICX_CAP_FEAT
        and #$20 | VICX_FEAT_KAWARI
        EXPECT_A $00, 3

        ; CAP_FEAT2, read-only
        EXPECT VICX_CAP_FEAT2, VICX_FEAT2_HIRES | VICX_FEAT2_BITMAP2 | VICX_FEAT2_TEXT | VICX_FEAT2_OPAQUE0 | VICX_FEAT2_PIXBLIT | VICX_FEAT2_MATH | VICX_FEAT2_PORTOFS | VICX_FEAT2_NOBADL, 4
        lda #$00
        sta VICX_CAP_FEAT2
        EXPECT VICX_CAP_FEAT2, VICX_FEAT2_HIRES | VICX_FEAT2_BITMAP2 | VICX_FEAT2_TEXT | VICX_FEAT2_OPAQUE0 | VICX_FEAT2_PIXBLIT | VICX_FEAT2_MATH | VICX_FEAT2_PORTOFS | VICX_FEAT2_NOBADL, 5

        ; STATUS2: 0, read-only
        EXPECT VICX_STATUS2, $00, 6
        lda #$FF
        sta VICX_STATUS2
        EXPECT VICX_STATUS2, $00, 7

        ; reset values: offsets, operands, flags and result all 0
        EXPECT VICX_P0_OFS,  $00, 8
        EXPECT VICX_P1_OFS,  $00, 9
        EXPECT VICX_MATH_AL, $00, 10
        EXPECT VICX_MATH_AH, $00, 11
        EXPECT VICX_MATH_BL, $00, 12
        EXPECT VICX_MATH_BH, $00, 13
        EXPECT VICX_MATH_OP, $00, 14
        EXPECT VICX_MATH_R0, $00, 15
        EXPECT VICX_MATH_R1, $00, 16
        EXPECT VICX_MATH_R2, $00, 17
        EXPECT VICX_MATH_R3, $00, 18

        ; MATH_R is read-only
        lda #$55
        sta VICX_MATH_R0
        sta VICX_MATH_R3
        EXPECT VICX_MATH_R0, $00, 19
        EXPECT VICX_MATH_R3, $00, 20

        ; still reserved: $D06B-$D06E read $FF and ignore writes
        ldx #$6B
@res:   lda #$00
        sta $D000,x
        lda $D000,x
        cmp #$FF
        beq @resok
        FAIL 21
@resok: inx
        cpx #$6F
        bne @res

        ; locked, $D05C is the stock mirror of $D01C; unlocked, CAP_FEAT2
        lda #$A5
        sta $D01C
        VICX_LOCK_SEQ
        EXPECT $D05C, $A5, 22
        VICX_UNLOCK_SEQ
        EXPECT VICX_CAP_FEAT2, VICX_FEAT2_HIRES | VICX_FEAT2_BITMAP2 | VICX_FEAT2_TEXT | VICX_FEAT2_OPAQUE0 | VICX_FEAT2_PIXBLIT | VICX_FEAT2_MATH | VICX_FEAT2_PORTOFS | VICX_FEAT2_NOBADL, 23
        lda #$00
        sta $D01C

        VICX_LOCK_SEQ
        PASS
