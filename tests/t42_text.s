; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t42_text - v3 text layers and 1-bit bitmaps (X3): layer mode bits 5-6 =
; 10 make a text layer of 8x8 cells, 11 a 1-bit bitmap.
;
; Layer 0 is a hires text layer, stride 80 (80 columns), over layer 1's
; grey (entry 6) 8-bit tiles.  Its character set at FNT: character 1 is
; $F0 on every line (the left half of the cell), and in the second set
; $0F.  Foreground bank 2 (+14), background 0 (transparent).  Blink is
; frozen in its hidden phase: +22 = 1 for two frames, then 0.  Cursor at
; column 2, row 1, lines 2-5.  Hires x = 8 * column; window y = 8 * row.
;   row 0   c0 red; c1 reverse; c2 second set; c3 underline; c4 blink
;           (hidden); c79 blue
;   row 1   c2, c3 green, the cursor over c2 on lines 2-5
;   row 3   c2 green; a split moves the cursor here with +21 bit 6 (blink):
;           hidden, so not drawn
;   row 11  c0, c1 yellow, scroll X 3 (a split at line 135)
;   from line 180, a split makes layer 0 a hires 1-bit bitmap (bytes $C3,
;   +14 entry $21 red, +15 entry $24 yellow); line 255 puts it back.
; HPIXEL x = 64 + hires x; y = window y + 35.
;
; RUN: -vicx -vicxfeat2 255
; HPIXEL: 64 38 FF0000
; HPIXEL: 68 38 808080
; HPIXEL: 72 38 808080
; HPIXEL: 76 38 FF0000
; HPIXEL: 80 38 808080
; HPIXEL: 84 38 FF0000
; HPIXEL: 88 38 FF0000
; HPIXEL: 92 38 808080
; HPIXEL: 92 42 FF0000
; HPIXEL: 96 38 808080
; HPIXEL: 696 38 0000FF
; HPIXEL: 700 38 808080
; HPIXEL: 80 44 00FF00
; HPIXEL: 84 44 808080
; HPIXEL: 80 46 808080
; HPIXEL: 84 46 00FF00
; HPIXEL: 88 46 00FF00
; HPIXEL: 80 62 00FF00
; HPIXEL: 84 62 808080
; HPIXEL: 64 127 FFFF00
; HPIXEL: 65 127 808080
; HPIXEL: 68 127 808080
; HPIXEL: 69 127 FFFF00
; HPIXEL: 64 205 FF0000
; HPIXEL: 65 205 FF0000
; HPIXEL: 66 205 FFFF00
; HPIXEL: 70 205 FF0000

.include "harness.inc"

MAT   = $03000                  ; screen matrix, 80 x 25
ATR   = $04000                  ; attributes, 80 x 25
BMP1  = MAT + 150 * 80          ; 1-bit rows for window lines 150-199
FNT   = $08000                  ; two character sets, 4 KB
MAP   = $01000                  ; 32x32 map for layer 1, every entry tile 0, bank 0
TILE1 = $02100                  ; layer 1: 8x8 8-bit tile, bytes $06

.code
main:
        CLEAR_SCREEN
        lda #$00
        sta $D020
        sta $D021

        VICX_UNLOCK_SEQ
        NEED_FEAT2 VICX_FEAT2_TEXT | VICX_FEAT2_HIRES, 2   ; the 80-column and 640-wide cases are hires

        SET_PAL 6,   $80, $80, $80
        SET_PAL $21, $FF, $00, $00
        SET_PAL $22, $00, $FF, $00
        SET_PAL $23, $00, $00, $FF
        SET_PAL $24, $FF, $FF, $00

        VICX_P0_SET MAT, VICX_STEP_1
        lda #$00
        P0_FILL 2000
        VICX_P0_SET ATR, VICX_STEP_1
        lda #$00
        P0_FILL 2000
        VICX_P0_SET BMP1, VICX_STEP_1
        lda #$C3
        P0_FILL 4000
        VICX_P0_SET FNT, VICX_STEP_1
        lda #$00
        P0_FILL 4096
        VICX_P0_SET FNT + 8, VICX_STEP_1
        lda #$F0
        P0_FILL 8
        VICX_P0_SET FNT + 2048 + 8, VICX_STEP_1
        lda #$0F
        P0_FILL 8
        VICX_P0_SET MAP, VICX_STEP_1
        lda #$00
        P0_FILL 2048
        VICX_P0_SET TILE1, VICX_STEP_1
        lda #$06
        P0_FILL 64

        ; the cells: offset, character, attribute
        ldy #0
@cell:  lda cells,y
        sta VICX_P0_ADDRL
        sta VICX_P1_ADDRL
        lda cells+1,y
        clc
        adc #>MAT
        sta VICX_P0_ADDRM
        lda cells+1,y
        clc
        adc #>ATR
        sta VICX_P1_ADDRM
        lda #VICX_STEP_0
        sta VICX_P0_ADDRH
        sta VICX_P1_ADDRH
        lda cells+2,y
        sta VICX_P0_DATA
        lda cells+3,y
        sta VICX_P1_DATA
        iny
        iny
        iny
        iny
        cpy #ncells * 4
        bne @cell

        VICX_P0_SET VICX_LAYER0, VICX_STEP_1
        ldx #0
:       lda setup0,x
        sta VICX_P0_DATA
        inx
        cpx #23
        bne :-
        VICX_P0_SET VICX_LAYER1, VICX_STEP_1
        ldx #0
:       lda setup1,x
        sta VICX_P0_DATA
        inx
        cpx #15
        bne :-

        ; blink: +22 = 1 just after a frame starts; the next frame start
        ; restarts it (shown), the one after flips it (hidden); then 0 holds it
        jsr wait_frame
        ldx #VICX_L_BLINK
        lda #1
        jsr poke_l0
        jsr wait_frame
        jsr wait_frame
        ldx #VICX_L_BLINK
        lda #0
        jsr poke_l0

        lda #VICX_CTRL_L0 | VICX_CTRL_L1 | VICX_CTRL_BGTRANS
        sta VICX_CTRL

        lda #4
        sta frames
frame:
        lda #0
        sta last
        ldy #0
@split: ldx splits,y
        cpx last
        beq :+
        stx last
        jsr wait_line
:       ldx splits+1,y
        lda splits+2,y
        jsr poke_l0
        iny
        iny
        iny
        cpy #nsplits * 3
        bne @split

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

; write A to layer 0's setup byte X, through port 1.  Keeps X and Y.
poke_l0:
        stx VICX_P1_ADDRL
        pha
        lda #>VICX_LAYER0
        sta VICX_P1_ADDRM
        lda #^VICX_LAYER0 | VICX_STEP_0
        sta VICX_P1_ADDRH
        pla
        sta VICX_P1_DATA
        rts

; wait until the frame counter moves
wait_frame:
        lda VICX_FRAME
:       cmp VICX_FRAME
        beq :-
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
; layer 0 setup bytes 0-22
setup0: .byte VICX_LMODE_TEXT | VICX_LMODE_HIRES, $00
        .byte <MAT, >MAT, ^MAT
        .byte <FNT, >FNT, ^FNT
        .byte 0, 0, 0, 0                ; scroll
        .byte 80, 0                     ; stride: 80 cells a row
        .byte $02                       ; foreground bank 2
        .byte $00                       ; background: transparent
        .byte <ATR, >ATR, ^ATR
        .byte 2, 1                      ; cursor column 2, row 1
        .byte 2 | (5 << 3)              ; lines 2-5, no blink
        .byte 0                         ; blink period
; layer 1 setup bytes 0-14
setup1: .byte VICX_LMODE_TILE8, $00
        .byte <MAP, >MAP, ^MAP
        .byte <TILE1, >TILE1, ^TILE1
        .byte 0, 0, 0, 0
        .byte 0, 0
        .byte 0
; cells: offset (little endian), character, attribute
cells:  .word 0
        .byte 1, $01
        .word 1
        .byte 1, $01 | VICX_ATTR_REVERSE
        .word 2
        .byte 1, $01 | VICX_ATTR_SET2
        .word 3
        .byte 1, $01 | VICX_ATTR_ULINE
        .word 4
        .byte 1, $01 | VICX_ATTR_BLINK
        .word 79
        .byte 1, $03
        .word 80 + 2
        .byte 1, $02
        .word 80 + 3
        .byte 1, $02
        .word 3 * 80 + 2
        .byte 1, $02
        .word 11 * 80
        .byte 1, $04
        .word 11 * 80 + 1
        .byte 1, $04
ncells = (* - cells) / 4
; raster splits: line, layer 0 setup byte, value (write during line L
; shows from L+1)
splits: .byte 64,  VICX_L_CURSY, 3
        .byte 64,  VICX_L_CURSLN, 2 | (5 << 3) | $40
        .byte 135, VICX_L_SCROLLX, 3
        .byte 180, VICX_L_SCROLLX, 0
        .byte 180, VICX_L_MODE, VICX_LMODE_BITMAP1 | VICX_LMODE_HIRES
        .byte 180, VICX_L_PALBANK, $21
        .byte 180, VICX_L_TEXTBG, $24
        .byte 255, VICX_L_MODE, VICX_LMODE_TEXT | VICX_LMODE_HIRES
        .byte 255, VICX_L_PALBANK, $02
        .byte 255, VICX_L_TEXTBG, $00
        .byte 255, VICX_L_CURSY, 1
        .byte 255, VICX_L_CURSLN, 2 | (5 << 3)
nsplits = (* - splits) / 3

.bss
frames: .res 1
last:   .res 1
