; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t48_framelatch - v2.1: with CTRL bit 6 set the layer setup is latched at
; the start of the frame (and when the bit is set), not at every line, so a
; change written while the picture is drawn shows from the next frame, all
; at once.  CTRL itself is still latched per line.  CAP_FEAT bit 5 reports
; the bit; without it the bit reads 0 and does nothing.
;
; Two bitmaps as in t11: A at $00000 (colour 32, blue), B at $10000
; (colour 36, green).  Every frame:
;   line  10: CTRL = layer 0 + background transparent (bit 6 clear),
;             base = A: lines 11 on show A
;   line  60: CTRL bit 6 set: the setup is latched now, with base A
;   line 120: base = B (one write of base byte +4)
;   line 180: CTRL = layer 0 only (bit 6 clear; the background hides the layer)
; With the latch, lines 11-180 show A; without it, B from line 121.
; Screenshot y = line - 16.  Background $D021 = black.
;
; Checks: CAP_FEAT bit 5 against VICE's -vicxframelatch; CTRL bit 6 reads
; back as written when CAP_FEAT bit 5 is set, else 0 (FAIL 1).
;
; RUN: -vicx
; PIXEL: 100 35 0000FF
; PIXEL: 100 104 0000FF
; PIXEL: 100 105 0000FF
; PIXEL: 100 164 0000FF
; PIXEL: 100 165 000000
; RUN: -vicx +vicxframelatch
; PIXEL: 100 104 0000FF
; PIXEL: 100 105 00FF00
; PIXEL: 100 164 00FF00
; PIXEL: 100 165 000000

.include "harness.inc"

CTRL_A = VICX_CTRL_L0 | VICX_CTRL_BGTRANS

.code
main:
        CLEAR_SCREEN
        lda #$00
        sta $D020
        sta $D021

        VICX_UNLOCK_SEQ

        ; CTRL bit 6 reads back only where CAP_FEAT bit 5 says it is there
        lda VICX_CAP_FEAT
        and #VICX_FEAT_FLATCH
        asl                             ; $20 -> $40
        sta expect
        lda #VICX_CTRL_FLATCH
        sta VICX_CTRL
        lda VICX_CTRL
        and #VICX_CTRL_FLATCH
        cmp expect
        beq :+
        FAIL 1
:       lda #0
        sta VICX_CTRL

        SET_PAL 32, $00, $00, $FF
        SET_PAL 36, $00, $FF, $00
        VICX_P0_SET $00000, VICX_STEP_1
        lda #32
        P0_FILL 64000
        VICX_P0_SET $10000, VICX_STEP_1
        lda #36
        P0_FILL 64000

        ; layer 0: 8-bit bitmap at $00000, stride 320
        VICX_P0_SET VICX_LAYER0, VICX_STEP_1
        lda #$03
        sta VICX_P0_DATA
        lda #$00
        ldx #11
:       sta VICX_P0_DATA
        dex
        bne :-
        lda #<320
        sta VICX_P0_DATA
        lda #>320
        sta VICX_P0_DATA

        ; port 0 stays on the base high byte for the splits
        VICX_P0_SET VICX_LAYER0 + 4, VICX_STEP_0

        lda #4
        sta frames
frame:
        ldx #10
        jsr wait_line
        lda #CTRL_A
        sta VICX_CTRL
        lda #$00
        sta VICX_P0_DATA                ; base = $00000

        ldx #60
        jsr wait_line
        lda #CTRL_A | VICX_CTRL_FLATCH
        sta VICX_CTRL                   ; latched now: base A

        ldx #120
        jsr wait_line
        lda #$01
        sta VICX_P0_DATA                ; base = $10000

        ldx #180
        jsr wait_line
        lda #VICX_CTRL_L0
        sta VICX_CTRL

        dec frames
        bne frame
.ifdef HW_RESULT
        lda #0
        jsr RESULT_HOOK
        jmp frame
.endif
        PASS

; wait for the start of raster line X (< 256)
wait_line:
:       cpx $D012
        beq :-
:       cpx $D012
        bne :-
        lda $D011
        bmi :-
        rts

.bss
frames: .res 1
expect: .res 1
