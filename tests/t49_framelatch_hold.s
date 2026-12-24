; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t49_framelatch_hold - v2.1: the frame latch held across the start of the
; frame, on layer 1.  t48 sets CTRL bit 6 in the middle of each frame; here
; it stays set over the frame's start, so what shows at the top is the copy
; made there.  Clearing the bit gives the live setup from the next line, and
; setting it again copies the live setup at once.
;
; Two bitmaps as in t48: A at $00000 (colour 32, blue), B at $10000
; (colour 36, green), on layer 1 (layer 0 off).  CTRL bit 6 is set once
; before the first frame.  Every frame:
;   line  10: base = A
;   line 120: base = B
;   line 180: CTRL bit 6 clear: the live setup (B) from line 181
;   line 200: CTRL bit 6 set: copied now (B)
;   line 220: base = A (shows from the next frame's start)
; With the latch: lines 11-180 show A (the copy made at the frame's start,
; after line 220's write), 181-250 B.  Without it: A to line 120, B to 220,
; then A.  Screenshot y = line - 16.  Background $D021 = black.
;
; Checks: CTRL bit 6 reads back as written when CAP_FEAT bit 5 is set, else
; 0 (FAIL 2).
;
; RUN: -vicx
; PIXEL: 100 64 0000FF
; PIXEL: 100 134 0000FF
; PIXEL: 100 174 00FF00
; PIXEL: 100 219 00FF00
; RUN: -vicx +vicxframelatch
; PIXEL: 100 64 0000FF
; PIXEL: 100 134 00FF00
; PIXEL: 100 174 00FF00
; PIXEL: 100 219 0000FF

.include "harness.inc"

CTRL_B = VICX_CTRL_L1 | VICX_CTRL_BGTRANS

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
        FAIL 2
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

        ; layer 1: 8-bit bitmap at $00000, stride 320
        VICX_P0_SET VICX_LAYER1, VICX_STEP_1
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
        VICX_P0_SET VICX_LAYER1 + 4, VICX_STEP_0

        lda #CTRL_B | VICX_CTRL_FLATCH
        sta VICX_CTRL                   ; held from here on

        lda #4
        sta frames
frame:
        ldx #10
        jsr wait_line
        lda #$00
        sta VICX_P0_DATA                ; base = $00000

        ldx #120
        jsr wait_line
        lda #$01
        sta VICX_P0_DATA                ; base = $10000

        ldx #180
        jsr wait_line
        lda #CTRL_B
        sta VICX_CTRL                   ; the live setup from line 181

        ldx #200
        jsr wait_line
        lda #CTRL_B | VICX_CTRL_FLATCH
        sta VICX_CTRL                   ; copied now: base B

        ldx #220
        jsr wait_line
        lda #$00
        sta VICX_P0_DATA                ; base = $00000, from the next frame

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
