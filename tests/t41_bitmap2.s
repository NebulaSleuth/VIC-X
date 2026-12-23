; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t41_bitmap2 - v3 2-bit bitmaps (X2): layer mode bits 5-6 = 01 make a
; bitmap of four pixels a byte, the left one in bits 7-6.  Pixel p is
; palette entry bank * 16 + group * 4 + p, with the bank in bits 0-3 of
; +14 and the group in bits 4-5.  Colour 0 is transparent unless the layer
; has opaque colour 0 (X4); the mode's bits 0-2 are ignored.  Double width
; and hires (X1) work as for 4-bit bitmaps.
;
; The bitmap is one line of bytes $1B (pixels 0, 1, 2, 3), stride 0.  Raster
; splits switch layer 0's mode byte and +14 in bands of 40 window lines (a
; write during line L takes effect from line L+1; screenshot y = line - 16).
; PIXEL x = 32 + window x, HPIXEL x = 64 + window hires x.  Layer 1, behind
; layer 0, is 8-bit tiles of entry 6 (grey) everywhere.
;   line  10  2-bit, bank 3 group 2           -> x 100-103: grey, 57, 58, 59
;   line  90  the same, opaque 0, bits 0-2 set -> x 100: entry 56
;   line 130  double width                    -> x 100-103: 58, 58, 59, 59; 104 grey
;   line 170  hires, bank 3 group 3           -> hires x 200-203: grey, 61, 62, 63
;   line 210  hires and double width, bank 15 group 3
;                                             -> x 100 grey, x 101 entry 253 (both halves)
;
; RUN: -vicx -vicxfeat2 255
; PIXEL: 132 54 808080
; PIXEL: 133 54 00FF00
; PIXEL: 134 54 0000FF
; PIXEL: 135 54 FFFF00
; PIXEL: 132 94 FF0000
; PIXEL: 133 94 00FF00
; PIXEL: 132 134 0000FF
; PIXEL: 133 134 0000FF
; PIXEL: 134 134 FFFF00
; PIXEL: 135 134 FFFF00
; PIXEL: 136 134 808080
; HPIXEL: 264 174 808080
; HPIXEL: 265 174 FF00FF
; HPIXEL: 266 174 FFFFFF
; HPIXEL: 267 174 FF8000
; HPIXEL: 264 214 808080
; HPIXEL: 265 214 808080
; HPIXEL: 266 214 00FF80
; HPIXEL: 267 214 00FF80

.include "harness.inc"

BMP   = $00000                  ; 80 bytes of $1B (stride 0: every row)
MAP   = $01000                  ; 32x32 map for layer 1, every entry tile 0, bank 0
TILE1 = $02100                  ; layer 1: 8x8 8-bit tile, bytes $06

.code
main:
        CLEAR_SCREEN
        lda #$00
        sta $D020
        sta $D021

        VICX_UNLOCK_SEQ
        NEED_FEAT2 VICX_FEAT2_BITMAP2 | VICX_FEAT2_OPAQUE0 | VICX_FEAT2_HIRES, 2   ; two of its bands are opaque or hires

        SET_PAL 6,   $80, $80, $80
        SET_PAL 56,  $FF, $00, $00      ; bank 3 group 2
        SET_PAL 57,  $00, $FF, $00
        SET_PAL 58,  $00, $00, $FF
        SET_PAL 59,  $FF, $FF, $00
        SET_PAL 60,  $00, $FF, $FF      ; bank 3 group 3
        SET_PAL 61,  $FF, $00, $FF
        SET_PAL 62,  $FF, $FF, $FF
        SET_PAL 63,  $FF, $80, $00
        SET_PAL 253, $00, $FF, $80      ; bank 15 group 3, pixel 1

        VICX_P0_SET BMP, VICX_STEP_1
        lda #$1B
        P0_FILL 80
        VICX_P0_SET MAP, VICX_STEP_1
        lda #$00
        P0_FILL 2048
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

        ; port 0 on layer 0's mode byte, port 1 on its +14, for the splits
        VICX_P0_SET VICX_LAYER0, VICX_STEP_0
        lda #<(VICX_LAYER0 + 14)
        sta VICX_P1_ADDRL
        lda #>(VICX_LAYER0 + 14)
        sta VICX_P1_ADDRM
        lda #^(VICX_LAYER0 + 14) | VICX_STEP_0
        sta VICX_P1_ADDRH

        lda #4
        sta frames
frame:
        ldy #0
@band:  ldx lines,y
        jsr wait_line
        lda modes,y
        sta VICX_P0_DATA
        lda banks,y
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
; layer setup bytes 0-14: mode, map size 32x32, base, tile base, scroll,
; stride, bank / group
setup0: .byte VICX_LMODE_BITMAP2, $00
        .byte <BMP, >BMP, ^BMP
        .byte 0, 0, 0
        .byte 0, 0, 0, 0
        .byte 0, 0                      ; stride 0
        .byte $23
setup1: .byte VICX_LMODE_TILE8, $00
        .byte <MAP, >MAP, ^MAP
        .byte <TILE1, >TILE1, ^TILE1
        .byte 0, 0, 0, 0
        .byte 0, 0
        .byte 0
lines:  .byte 10, 90, 130, 170, 210
modes:  .byte VICX_LMODE_BITMAP2
        .byte VICX_LMODE_BITMAP2 | VICX_LMODE_OPAQUE0 | $07
        .byte VICX_LMODE_BITMAP2 | VICX_LMODE_DOUBLE
        .byte VICX_LMODE_BITMAP2 | VICX_LMODE_HIRES
        .byte VICX_LMODE_BITMAP2 | VICX_LMODE_HIRES | VICX_LMODE_DOUBLE
banks:  .byte $23, $23, $23, $33, $3F

.bss
frames: .res 1
