; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; k04_kawari_bitmaps - Kawari's bitmap modes on layer 0 (notes/v3-plan.md
; section 8.4), split mid-frame as Kawari's split demo does: 320x200x16
; (mode 010) at the top, 160x200x16 (mode 100, base VIDEO_MODE2 bits 0-1 x
; 16 KB) from raster line 141, and 640x200x4 (mode 011, colour group
; VIDEO_MODE2 bits 4-5) from line 191.  Colour 0 is opaque (palette entry
; 0, black, not $D021's blue), the palette comes from the overlay, the
; high nibble is the left pixel, and the VIC-II border stays in front.
;
; RUN: -vicx -vicxfeat2 255 -vicxkawari
; EXIT: cycle-limit
; PIXEL: 32 35 FF0000
; PIXEL: 33 35 00FF00
; PIXEL: 32 36 000000
; PIXEL: 33 36 000000
; PIXEL: 20 36 7385FF
; PIXEL: 32 140 0000FF
; PIXEL: 33 140 0000FF
; PIXEL: 34 140 FFFF00
; PIXEL: 35 140 FFFF00
; HPIXEL: 64 190 FFFF00
; HPIXEL: 65 190 FFFF00
; HPIXEL: 66 190 0000FF
; HPIXEL: 67 190 FFFF00

.include "harness.inc"

.code
main:
        lda #0                          ; border light blue stays
        KW_UNLOCK_SEQ
        lda #KW_F_INC_A
        sta KW_FLAGS
        lda #0
        sta KW_A_LO
        sta KW_A_HI
        ; 320x200x16 at $0000: row 0 pixels 1, 2, ...; row 1 zeros
        ldx #160
:       lda #$12
        sta KW_A_VAL
        dex
        bne :-
        ldx #160
:       lda #$00
        sta KW_A_VAL
        dex
        bne :-
        ; 160x200x16 at $8000 (VIDEO_MODE2 2 x 16 KB): every byte $34,
        ; pixels 3 and 4; 640x200x4 at $8000 too (VIDEO_MODE2 bit 0): the
        ; same bytes are 0, 3, 1, 0, in group 1 entries 4, 7, 5, 4
        lda #$00
        sta KW_A_LO
        lda #$80
        sta KW_A_HI
        ldy #128                        ; 32 KB of $34
        ldx #0
:       lda #$34
        sta KW_A_VAL
        dex
        bne :-
        dey
        bne :-

        ; the palette: 1 red, 2 green, 3 blue, 4 yellow; group 1 (entries
        ; 4-7) of the 2-bit mode: 4 yellow, 5 blue, 6 green, 7 yellow
        lda #KW_F_OVERLAY | KW_F_INC_A
        sta KW_FLAGS
        lda #KW_OV_PALETTE
        sta KW_A_LO
        ldx #0
:       lda pal,x
        sta KW_A_VAL
        inx
        cpx #32
        bne :-
        lda #0
        sta KW_FLAGS

frame:  lda #$50                        ; hires, 320x200x16
        sta KW_VMODE1
        lda #0
        sta KW_VMODE2
:       lda $D012                       ; wait for line 141
        cmp #141
        bne :-
        lda #$90                        ; 160x200x16
        sta KW_VMODE1
        lda #2                          ; base 2 x 16 KB = $8000
        sta KW_VMODE2
:       lda $D012
        cmp #191
        bne :-
        lda #$70                        ; 640x200x4
        sta KW_VMODE1
        lda #$11                        ; base $8000, group 1
        sta KW_VMODE2
:       lda $D012                       ; to the bottom, then the top again
        cmp #255
        bne :-
:       lda $D011
        bpl :-
:       lda $D011
        bmi :-
        jmp frame

pal:    .byte 0, 0, 0, 0
        .byte 63, 0, 0, 0
        .byte 0, 63, 0, 0
        .byte 0, 0, 63, 0
        .byte 63, 63, 0, 0
        .byte 0, 0, 63, 0
        .byte 0, 63, 0, 0
        .byte 63, 63, 0, 0
