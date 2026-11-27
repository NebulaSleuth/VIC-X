; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t40_hires - v2 hires layers (X1): with layer mode bit 7 a 4-bit layer has
; 640 pixels across the 320-pixel window, two per C64 pixel; with double
; width it is back to one per C64 pixel; hires with an 8-bit mode is
; reserved and draws nothing, and so are hires 8x8 tiles.
;
; Raster splits switch layer 0 between six setups, in bands of 40 window
; lines (20 for the two reserved ones) (a write during line L takes effect from line L+1; window
; y = line - 51, screenshot y = line - 16).  With VIC-X on the screenshot
; has two pixels per C64 pixel: HPIXEL x = 64 + window hires x, PIXEL x is
; in C64 pixels.  Layer 1, behind layer 0, is 8-bit tiles of entry 6 (grey)
; everywhere.
;   line  10  4-bit hires bitmap, bytes $12   -> entries 1, 2 alternating per hires pixel
;   line  90  the same, double width          -> 1, 1, 2, 2: one per C64 pixel
;   line 130  4-bit hires 16x16 tiles, bytes $34, scroll X 1
;                                             -> hires x 200 is tile pixel 9 (4), 201 pixel 10 (3)
;   line 170  8-bit hires bitmap: reserved    -> nothing: layer 1's grey
;   line 190  4-bit hires 8x8 tiles: reserved -> nothing: layer 1's grey
;   line 210  4-bit hires bitmap, bytes $10   -> entry 1, then colour 0: layer 1's grey
;   line 230  the same in extended mode 10 (X3 text, not built): nothing -> layer 1's grey
;
; RUN: -vicx
; HPIXEL: 264 54 FF0000
; HPIXEL: 265 54 0000FF
; HPIXEL: 264 94 FF0000
; HPIXEL: 265 94 FF0000
; HPIXEL: 266 94 0000FF
; HPIXEL: 264 134 FFFF00
; HPIXEL: 265 134 00FF00
; HPIXEL: 264 170 808080
; HPIXEL: 265 170 808080
; HPIXEL: 264 190 808080
; HPIXEL: 265 190 808080
; HPIXEL: 264 214 FF0000
; HPIXEL: 265 214 808080
; PIXEL: 132 214 FF0000
; HPIXEL: 264 230 808080
; HPIXEL: 265 230 808080

.include "harness.inc"

BMPA  = $00000                  ; 320 bytes of $12 (stride 0: every row)
BMPB  = $00200                  ; 320 bytes of $10
MAP   = $01000                  ; 32x32 map, every entry tile 0, bank 0
TILE0 = $02000                  ; layer 0: 16x16 4-bit tile (8x8: its first half), bytes $34
TILE1 = $02100                  ; layer 1: 8x8 8-bit tile, bytes $06

.code
main:
        CLEAR_SCREEN
        lda #$00
        sta $D020
        sta $D021

        VICX_UNLOCK_SEQ
        lda VICX_CAP_FEAT2
        and #VICX_FEAT2_HIRES
        EXPECT_A VICX_FEAT2_HIRES, 2

        SET_PAL 1,  $FF, $00, $00
        SET_PAL 2,  $00, $00, $FF
        SET_PAL 3,  $00, $FF, $00
        SET_PAL 4,  $FF, $FF, $00
        SET_PAL 6,  $80, $80, $80
        SET_PAL 18, $FF, $FF, $FF       ; $12: would show if 8-bit hires drew

        VICX_P0_SET BMPA, VICX_STEP_1
        lda #$12
        P0_FILL 320
        VICX_P0_SET BMPB, VICX_STEP_1
        lda #$10
        P0_FILL 320
        VICX_P0_SET MAP, VICX_STEP_1
        lda #$00
        P0_FILL 2048
        VICX_P0_SET TILE0, VICX_STEP_1
        lda #$34
        P0_FILL 128
        VICX_P0_SET TILE1, VICX_STEP_1
        lda #$06
        P0_FILL 64

        VICX_P0_SET VICX_LAYER0, VICX_STEP_1
        ldx #0
:       lda setup0,x
        sta VICX_P0_DATA
        inx
        cpx #15
        bne :-
        VICX_P0_SET VICX_LAYER1, VICX_STEP_1
        ldx #0
:       lda setup1,x
        sta VICX_P0_DATA
        inx
        cpx #15
        bne :-

        lda #VICX_CTRL_L0 | VICX_CTRL_L1 | VICX_CTRL_BGTRANS
        sta VICX_CTRL

        ; port 0 on layer 0's mode byte, port 1 on its base for the splits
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
        cpy #7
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
; layer setup bytes 0-14: mode, map size 32x32, base, tile base, scroll X,
; scroll Y, stride, bank
setup0: .byte VICX_LMODE_BITMAP4 | VICX_LMODE_HIRES, $00
        .byte <BMPA, >BMPA, ^BMPA
        .byte <TILE0, >TILE0, ^TILE0
        .byte 1, 0, 0, 0                ; scroll X 1 (tiles only)
        .byte 0, 0                      ; stride 0
        .byte 0
setup1: .byte VICX_LMODE_TILE8, $00
        .byte <MAP, >MAP, ^MAP
        .byte <TILE1, >TILE1, ^TILE1
        .byte 0, 0, 0, 0
        .byte 0, 0
        .byte 0
lines:  .byte 10, 90, 130, 170, 190, 210, 230
modes:  .byte VICX_LMODE_BITMAP4 | VICX_LMODE_HIRES
        .byte VICX_LMODE_BITMAP4 | VICX_LMODE_HIRES | VICX_LMODE_DOUBLE
        .byte VICX_LMODE_TILE4 | VICX_LMODE_TILE16 | VICX_LMODE_HIRES
        .byte VICX_LMODE_BITMAP8 | VICX_LMODE_HIRES
        .byte VICX_LMODE_TILE4 | VICX_LMODE_HIRES
        .byte VICX_LMODE_BITMAP4 | VICX_LMODE_HIRES
        .byte VICX_LMODE_BITMAP4 | VICX_LMODE_HIRES | $40   ; extended mode 10
base2:  .byte <BMPA, <BMPA, <MAP, <BMPA, <MAP, <BMPB, <BMPB
base3:  .byte >BMPA, >BMPA, >MAP, >BMPA, >MAP, >BMPB, >BMPB
base4:  .byte ^BMPA, ^BMPA, ^MAP, ^BMPA, ^MAP, ^BMPB, ^BMPB

.bss
frames: .res 1
