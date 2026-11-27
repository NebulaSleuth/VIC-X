; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t39_opaque0 - v2 opaque colour 0 (X4): with layer mode bit 4 set, colour 0
; is drawn as palette entry 0 (8-bit) or the bank's entry 0 (4-bit) instead
; of being transparent; without it, colour 0 shows what is behind.
;
; Raster splits switch layer 0 between five setups, one per band of 40
; window lines (a write during line L takes effect from line L+1; window
; y = line - 51, screenshot y = line - 16, x = window x + 32):
;   line  10  8-bit bitmap of colour 0, opaque        -> entry 0 (2040C0)
;   line  90  the same, not opaque                     -> $D021 (black)
;   line 130  4-bit bitmap, bank 3, opaque: left half colour 0, right half
;             colour 5                                 -> entry 48 (C08020), entry 53 (00FF00)
;   line 170  the same, not opaque                     -> black, entry 53
;   line 210  4-bit 8x8 tiles, all colour 0, map entries in bank 5, opaque
;                                                      -> entry 80 (FF00FF)
; The VIC-II background is transparent (CTRL bit 4) and black; palette entry 0
; is not black, so it can only come from the layer.
;
; RUN: -vicx
; PIXEL: 100 54 2040C0
; PIXEL: 100 94 000000
; PIXEL: 100 134 C08020
; PIXEL: 300 134 00FF00
; PIXEL: 100 174 000000
; PIXEL: 300 174 00FF00
; PIXEL: 100 214 FF00FF

.include "harness.inc"

BMP8  = $00000                  ; 8-bit bitmap, all colour 0 (stride 160)
BMP4  = $10000                  ; 4-bit bitmap, stride 160
MAP   = $18000                  ; 32x32 tile map
TILES = $1A000                  ; tile 0: 8x8, 4-bit, all colour 0

.code
main:
        CLEAR_SCREEN
        lda #$00
        sta $D020
        sta $D021

        VICX_UNLOCK_SEQ
        lda VICX_CAP_FEAT2
        and #VICX_FEAT2_OPAQUE0
        EXPECT_A VICX_FEAT2_OPAQUE0, 2

        SET_PAL 0,  $20, $40, $C0
        SET_PAL 48, $C0, $80, $20
        SET_PAL 53, $00, $FF, $00
        SET_PAL 80, $FF, $00, $FF

        VICX_P0_SET BMP8, VICX_STEP_1
        lda #$00
        P0_FILL 32000

        ; 4-bit bitmap: each row 80 bytes of colour 0, then 80 of colour 5
        VICX_P0_SET BMP4, VICX_STEP_1
        lda #200
        sta rows
@row:   lda #$00
        ldx #80
:       sta VICX_P0_DATA
        dex
        bne :-
        lda #$55
        ldx #80
:       sta VICX_P0_DATA
        dex
        bne :-
        dec rows
        bne @row

        ; map: every entry tile 0, bank 5
        VICX_P0_SET MAP, VICX_STEP_1
        P0_FILL16 $5000, 1024
        VICX_P0_SET TILES, VICX_STEP_1
        lda #$00
        P0_FILL 32

        ; layer 0: tile base TILES, stride 160, bank 3 (the rest set per band)
        VICX_P0_SET VICX_LAYER0, VICX_STEP_1
        ldx #0
:       lda setup,x
        sta VICX_P0_DATA
        inx
        cpx #15
        bne :-

        lda #VICX_CTRL_L0 | VICX_CTRL_BGTRANS
        sta VICX_CTRL

        ; port 0 on the mode byte, port 1 on the base for the splits
        VICX_P0_SET VICX_LAYER0, VICX_STEP_0
        lda #<(VICX_LAYER0 + 2)
        sta VICX_P1_ADDRL
        lda #>(VICX_LAYER0 + 2)
        sta VICX_P1_ADDRM
        lda #^(VICX_LAYER0 + 2) | VICX_STEP_1
        sta VICX_P1_ADDRH

        lda #4
        sta frames
frame:
        ldy #0
@band:  ldx lines,y
        jsr wait_line
        lda modes,y
        sta VICX_P0_DATA
        lda #<(VICX_LAYER0 + 2)
        sta VICX_P1_ADDRL
        lda base2,y
        sta VICX_P1_DATA
        lda base3,y
        sta VICX_P1_DATA
        lda base4,y
        sta VICX_P1_DATA
        iny
        cpy #5
        bne @band

        dec frames
        bne frame
.ifdef HW_RESULT
        ; on hardware the screenshot comes later: show the result, and keep
        ; the splits going
        lda #0
        jsr RESULT_HOOK
        jmp frame
.endif
        VICX_LOCK_SEQ
        PASS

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
; layer setup bytes 0-14: mode (per band), map size 32x32, base (per band),
; tile base TILES, scroll 0, stride 160, bank 3
setup:  .byte VICX_LMODE_BITMAP8 | VICX_LMODE_OPAQUE0, $00
        .byte <BMP8, >BMP8, ^BMP8
        .byte <TILES, >TILES, ^TILES
        .byte 0, 0, 0, 0
        .byte <160, >160
        .byte 3
lines:  .byte 10, 90, 130, 170, 210
modes:  .byte VICX_LMODE_BITMAP8 | VICX_LMODE_OPAQUE0
        .byte VICX_LMODE_BITMAP8
        .byte VICX_LMODE_BITMAP4 | VICX_LMODE_OPAQUE0
        .byte VICX_LMODE_BITMAP4
        .byte VICX_LMODE_TILE4 | VICX_LMODE_OPAQUE0
base2:  .byte <BMP8, <BMP8, <BMP4, <BMP4, <MAP
base3:  .byte >BMP8, >BMP8, >BMP4, >BMP4, >MAP
base4:  .byte ^BMP8, ^BMP8, ^BMP4, ^BMP4, ^MAP

.bss
rows:   .res 1
frames: .res 1
