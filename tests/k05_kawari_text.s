; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; k05_kawari_text - Kawari's 80x25 text mode on a hires text layer
; (notes/v3-plan.md sections 8.4 and 8.6), set up as Kawari's 80-column
; driver does (VIDEO_MODE1 16, VIDEO_MODE2 $32: characters at $0000,
; matrix $1000, attributes $1800).  Character 1's first line is $80 in the
; first set and $FF in the second (+2 KB).  Cell 0 shows character 1 with
; attribute 1 (red), cell 1 the same with attribute bit 7 (second set),
; cell 2 a blank with the cursor on it (overlay $85/$86 = $1002), cell 3
; reversed.  $D018 bit 1 is set, so the sets swap: cell 0 shows $FF, cell
; 1 $80.  The background is $D021 (green, 5 in the palette), opaque.  The
; run ends two frames in, while the cursor's blink still shows it.
;
; RUN: -vicx -vicxfeat2 255 -vicxkawari
; HPIXEL: 64 35 FF0000
; HPIXEL: 65 35 FF0000
; HPIXEL: 72 35 FF0000
; HPIXEL: 73 35 00FF00
; HPIXEL: 80 36 FF0000
; HPIXEL: 87 41 FF0000
; HPIXEL: 88 36 FF0000
; HPIXEL: 64 36 00FF00
; HPIXEL: 64 45 00FF00

.include "harness.inc"

.macro VPOKE addr, value
        lda #<(addr)
        sta KW_A_LO
        lda #>(addr)
        sta KW_A_HI
        lda #value
        sta KW_A_VAL
.endmacro

.code
main:
        KW_UNLOCK_SEQ
        lda #0
        sta KW_FLAGS
        ; clear 8 KB: the font, the matrix and the attributes
        lda #KW_F_INC_A
        sta KW_FLAGS
        lda #0
        sta KW_A_LO
        sta KW_A_HI
        ldy #32
        ldx #0
:       sta KW_A_VAL
        dex
        bne :-
        dey
        bne :-
        lda #0
        sta KW_FLAGS
        VPOKE $0008, $80                ; character 1, line 0, first set
        VPOKE $0808, $FF                ; second set
        VPOKE $1000, 1                  ; cells 0, 1, 3: character 1
        VPOKE $1001, 1
        VPOKE $1003, 1
        VPOKE $1800, $01                ; red
        VPOKE $1801, $81                ; red, second set
        VPOKE $1802, $01
        VPOKE $1803, $41                ; reversed

        ; palette: 1 red, 5 green
        lda #KW_F_OVERLAY | KW_F_INC_A
        sta KW_FLAGS
        lda #KW_OV_PALETTE + 4
        sta KW_A_LO
        lda #63
        sta KW_A_VAL
        lda #0
        sta KW_A_VAL
        sta KW_A_VAL
        lda #KW_OV_PALETTE + 20
        sta KW_A_LO
        lda #0
        sta KW_A_VAL
        lda #63
        sta KW_A_VAL
        lda #0
        sta KW_A_VAL
        ; the cursor at cell 2
        lda #KW_OV_CURSOR
        sta KW_A_LO
        lda #$02
        sta KW_A_VAL
        lda #$10
        sta KW_A_VAL
        lda #0
        sta KW_FLAGS

        lda #5
        sta $D021
        lda $D018
        ora #$02                        ; lower case: the sets swap
        sta $D018
        lda #16                         ; hires, 80x25 text, characters at $0000
        sta KW_VMODE1
        lda #$32
        sta KW_VMODE2

        ldx #3                          ; two whole frames
:       lda $D011
        bpl :-
:       lda $D011
        bmi :-
        dex
        bne :--
        PASS
