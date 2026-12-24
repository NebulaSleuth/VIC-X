; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t36_caps2 - v2 capability reporting: CAP_FEAT bit 7, CAP_FEAT2, STATUS2,
; the v2 and v3 registers' reset values, read-only registers, the registers still
; reserved, and the v2 and v3 addresses while locked.
;
; Values in the VICE model with its default feature set, VIC-X v2.1:
; CAP_FEAT2 $A0 (X6 maths unit and X8 no badlines), CAP_FEAT bit 5 set
; (v2.1's frame latch, t48) and bit 6 (the Kawari front-end) clear, STATUS2 $00, and $FF at the
; port offset registers, which ignore writes.  With every v3 feature
; switched on (V3_ALL: v36_caps2.s is this test again, run with
; -vicxfeat2 255 -vicxkawari) CAP_FEAT2 is $FF (also X1 hires layers, X2
; 2-bit bitmaps, X3 text layers, X4 opaque colour 0, X5 pixel blitter and X7
; port offsets) and CAP_FEAT bit 6 is set (k01).
;
; On hardware (HW_RESULT) CAP_FEAT2 is the build's own: any value passes, as
; long as it is read-only.  A build without port offsets or the maths unit
; reads $FF at that feature's registers, and that is what is checked there.
;
; RUN: -vicx

.include "harness.inc"

.code
main:
        VICX_UNLOCK_SEQ

        ; CAP_FEAT bit 7: CAP_FEAT2 is valid; bit 5 the v2.1 frame latch
        ; (t48), set in VICE's default set, either on hardware
        lda VICX_CAP_FEAT
        and #VICX_FEAT_FEAT2
        EXPECT_A VICX_FEAT_FEAT2, 2
  .ifndef HW_RESULT
        lda VICX_CAP_FEAT
        and #VICX_FEAT_FLATCH
        EXPECT_A VICX_FEAT_FLATCH, 3
  .endif

        ; CAP_FEAT2, read-only (every bit written the other way)
        lda VICX_CAP_FEAT2
        sta feat2
  .ifndef HW_RESULT
    .ifdef V3_ALL
        EXPECT_A VICX_FEAT2_HIRES | VICX_FEAT2_BITMAP2 | VICX_FEAT2_TEXT | VICX_FEAT2_OPAQUE0 | VICX_FEAT2_PIXBLIT | VICX_FEAT2_MATH | VICX_FEAT2_PORTOFS | VICX_FEAT2_NOBADL, 4
        lda VICX_CAP_FEAT
        and #VICX_FEAT_KAWARI
        EXPECT_A VICX_FEAT_KAWARI, 24
    .else
        EXPECT_A VICX_FEAT2_MATH | VICX_FEAT2_NOBADL, 4
        lda VICX_CAP_FEAT
        and #VICX_FEAT_KAWARI
        EXPECT_A $00, 24
    .endif
        lda feat2
  .endif
        eor #$FF
        sta VICX_CAP_FEAT2
        EXPECT_SAME VICX_CAP_FEAT2, feat2, 5

        ; STATUS2: 0, read-only
        EXPECT VICX_STATUS2, $00, 6
        lda #$FF
        sta VICX_STATUS2
        EXPECT VICX_STATUS2, $00, 7

        ; reset values: offsets, operands, flags and result all 0 ($FF in
        ; a build without the feature)
        lda #VICX_FEAT2_PORTOFS
        jsr reset_value
        EXPECT_SAME VICX_P0_OFS,  want, 8
        EXPECT_SAME VICX_P1_OFS,  want, 9
        lda #VICX_FEAT2_MATH
        jsr reset_value
        EXPECT_SAME VICX_MATH_AL, want, 10
        EXPECT_SAME VICX_MATH_AH, want, 11
        EXPECT_SAME VICX_MATH_BL, want, 12
        EXPECT_SAME VICX_MATH_BH, want, 13
        EXPECT_SAME VICX_MATH_OP, want, 14
        EXPECT_SAME VICX_MATH_R0, want, 15
        EXPECT_SAME VICX_MATH_R1, want, 16
        EXPECT_SAME VICX_MATH_R2, want, 17
        EXPECT_SAME VICX_MATH_R3, want, 18

        ; in a build without port offsets their registers ignore writes
        ; (with them, t37 checks what they do)
        lda feat2
        and #VICX_FEAT2_PORTOFS
        beq :+
        jmp ofsok
:
        lda #$12
        sta VICX_P0_OFS
        sta VICX_P0_ODATA
        sta VICX_P1_OFS
        sta VICX_P1_ODATA
        EXPECT VICX_P0_OFS,   $FF, 25
        EXPECT VICX_P0_ODATA, $FF, 26
        EXPECT VICX_P1_OFS,   $FF, 27
        EXPECT VICX_P1_ODATA, $FF, 28
ofsok:
        ; and without the maths unit its registers do
        lda feat2
        and #VICX_FEAT2_MATH
        beq :+
        jmp mathok
:
        lda #$12
        sta VICX_MATH_AL
        sta VICX_MATH_BH
        sta VICX_MATH_OP
        EXPECT VICX_MATH_AL, $FF, 29
        EXPECT VICX_MATH_BH, $FF, 30
        EXPECT VICX_MATH_OP, $FF, 31
        EXPECT VICX_MATH_R0, $FF, 32
mathok:

        ; MATH_R is read-only
        lda #$55
        sta VICX_MATH_R0
        sta VICX_MATH_R3
        EXPECT_SAME VICX_MATH_R0, want, 19
        EXPECT_SAME VICX_MATH_R3, want, 20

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
        EXPECT_SAME VICX_CAP_FEAT2, feat2, 23
        lda #$00
        sta $D01C

        VICX_LOCK_SEQ
        PASS

; want = $00 if the build has the CAP_FEAT2 bit in A, else $FF
reset_value:
        ldx #$00
        and feat2
        bne :+
        dex
:       stx want
        rts

.bss
feat2:  .res 1
want:   .res 1
