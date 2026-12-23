; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t44_nobadlines - v2 no badlines (X8): CTRL bit 5 stops the VIC-II's
; badlines and hides its graphics (v3-plan.md section 1.6).
;
; CPU time: a loop counts its passes from raster line $40 to line $58, which
; holds three badlines ($43, $4B, $53 with YSCROLL 3).  With bit 5 set the
; count matches a frame with DEN off (no badlines at all), within one pass;
; with it clear the count is several passes lower, and the same again after
; the bit is cleared.
;
; Graphics: the screen is full of reverse spaces (solid foreground, white).
; Layer 0 is an 8-bit bitmap of colour $20 behind the VIC-II, palette entry
; $20 $2040C0, with the VIC-II background transparent (CTRL bit 4); it needs
; no other feature (it was opaque colour 0, X4, until v2.0 was X6 and X8).  A
; raster split sets bit 5 from line 150 to line 250:
;   line 100  the characters show in front of the layer -> not $2040C0
;   line 200  the graphics are background, so the layer shows -> $2040C0
; VIC-II sprite 0 is behind the graphics ($D01B), at lines 181-201: it shows
; in front of the hidden graphics and they never collide with it ($D01F);
; moved up to lines 81-101 it collides with the characters.
; (Screenshot y = line - 16, x = window x + 32; the sprite's x is 100-123.)
;
; RUN: -vicx
; PIXEL: 100 84 !2040C0
; PIXEL: 100 184 2040C0
; PIXEL: 140 174 !2040C0
; PIXEL: 140 194 2040C0

.include "harness.inc"

BMP8  = $00000                  ; 8-bit bitmap, all colour $20 (stride 160)
SPRBLK = 13                     ; VIC-II sprite data at $0340
SPR_HIDDEN = 180                ; sprite 0 y: lines 181-201
SPR_SHOWN  = 80                 ; lines 81-101
CTRL_TOP = VICX_CTRL_L0 | VICX_CTRL_BGTRANS
CTRL_LOW = VICX_CTRL_L0 | VICX_CTRL_BGTRANS | VICX_CTRL_NOBADL

.code
main:
        lda #$A0                ; reverse space everywhere, white
        ldx #0
:       sta $0400,x
        sta $0500,x
        sta $0600,x
        sta $06E8,x
        inx
        bne :-
        lda #1
:       sta $D800,x
        sta $D900,x
        sta $DA00,x
        sta $DAE8,x
        inx
        bne :-
        lda #$00
        sta $D020
        lda #$06
        sta $D021
        lda #$1B
        sta $D011

        VICX_UNLOCK_SEQ
        NEED_FEAT2 VICX_FEAT2_NOBADL, 2
        lda #VICX_CTRL_NOBADL
        sta VICX_CTRL
        EXPECT VICX_CTRL, VICX_CTRL_NOBADL, 3

        ; --- CPU time -------------------------------------------------------
        lda #0
        sta VICX_CTRL
        jsr measure
        sta n_off
        lda #VICX_CTRL_NOBADL
        sta VICX_CTRL
        jsr measure
        sta n_x8
        lda #0
        sta VICX_CTRL
        jsr measure
        sta n_off2
        ldx #$10                ; DEN off before line $30: no badlines this frame
        jsr wait_line
        lda #$0B
        sta $D011
        jsr measure
        sta n_none
        lda #$1B
        sta $D011

        lda n_x8                ; bit 5: the same CPU time as no badlines
        sec
        sbc n_none
        clc
        adc #1
        cmp #3
        bcc :+
        FAIL 4
:       lda n_none              ; the badlines do cost time without it
        sec
        sbc n_off
        cmp #6
        bcs :+
        FAIL 5
:       lda n_off2              ; and cost it again once the bit is clear
        sec
        sbc n_off
        clc
        adc #1
        cmp #3
        bcc :+
        FAIL 6
:
        ; --- graphics, sprite and collisions -------------------------------
        SET_PAL $20, $20, $40, $C0
        VICX_P0_SET BMP8, VICX_STEP_1
        lda #$20
        P0_FILL 32000
        VICX_P0_SET VICX_LAYER0, VICX_STEP_1
        ldx #0
:       lda setup,x
        sta VICX_P0_DATA
        inx
        cpx #15
        bne :-

        lda #$FF                ; sprite 0: a solid block, red, behind the graphics
        ldx #62
:       sta SPRBLK * 64,x
        dex
        bpl :-
        lda #SPRBLK
        sta $07F8
        lda #124
        sta $D000
        lda #SPR_HIDDEN
        sta $D001
        lda #0
        sta $D010
        lda #2
        sta $D027
        lda #1
        sta $D01B
        sta $D015

        jsr frame               ; settle, then a frame to clear $D01F
        lda $D01F
        jsr frame
        lda $D01F               ; hidden graphics: no collision
        and #1
        EXPECT_A 0, 7

        lda #SPR_SHOWN
        sta $D001
        jsr frame
        lda $D01F
        jsr frame
        lda $D01F               ; characters shown: a collision
        and #1
        EXPECT_A 1, 8

        lda #SPR_HIDDEN
        sta $D001
        lda #3
        sta frames
:       jsr frame
        dec frames
        bne :-
.ifdef HW_RESULT
        ; on hardware the screenshot comes later: show the result, and keep
        ; the split going
        lda #0
        jsr RESULT_HOOK
:       jsr frame
        jmp :-
.endif
        lda #0
        sta VICX_CTRL
        VICX_LOCK_SEQ
        PASS

; one frame of the split, from line 150 to line 250
frame:
        ldx #150
        jsr wait_line
        lda #CTRL_LOW
        sta VICX_CTRL
        ldx #250
        jsr wait_line
        lda #CTRL_TOP
        sta VICX_CTRL
        rts

; passes of the loop from the start of line $40 until line $58, in A
measure:
        ldx #$40
        jsr wait_line
        ldx #0
:       inx
        lda $D012
        cmp #$58
        bne :-
        txa
        rts

; wait for the start of raster line X (< 256)
wait_line:
:       cpx $D012                       ; leave the line if we are in it
        beq :-
:       cpx $D012
        bne :-
        lda $D011
        bmi :-
        rts

.rodata
; layer setup bytes 0-14, as in t39: 8-bit bitmap of colour 0, opaque
setup:  .byte VICX_LMODE_BITMAP8, $00
        .byte <BMP8, >BMP8, ^BMP8
        .byte 0, 0, 0
        .byte 0, 0, 0, 0
        .byte <160, >160
        .byte 0

.bss
n_off:  .res 1
n_x8:   .res 1
n_off2: .res 1
n_none: .res 1
frames: .res 1
