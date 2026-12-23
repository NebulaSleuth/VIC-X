; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; k07_kawari_blit - Kawari's blitter on the pixel blitter (X5)
; (notes/v3-plan.md section 8.5), at the 4-bit depth of mode 010 (hires
; off, so nothing shows): the source set with 32 (width, height, pointer,
; x, y, stride), then 64 with the destination and flags.  A 3x2 rectangle
; from pixel (1, 1) of a 4-byte-stride source goes to pixel (2, 0) with
; XOR, then to another bitmap with colour 3 transparent; $D03D reads 0
; when each is done.
;
; Source ($0000, stride 4): row 1 = $12 $34 $56 $78, row 2 = $9A $BC $DE $F0.
; XOR into $1000 (all $F0): row 0 $F0 $D3 $B0, row 1 $F0 $5B $30.
; Transparent 3 into $1100 (zeros): row 0 $20 $40, row 1 $AB $C0.
;
; RUN: -vicx -vicxfeat2 255 -vicxkawari

.include "harness.inc"

.macro VPOKE addr, value
        lda #<(addr)
        sta KW_A_LO
        lda #>(addr)
        sta KW_A_HI
        lda #value
        sta KW_A_VAL
.endmacro

.macro PEEKV addr, value, code
        lda #0
        sta KW_FLAGS
        sta KW_IDX_A                    ; the blit leaves IDX A as its pointer
        lda #<(addr)
        sta KW_A_LO
        lda #>(addr)
        sta KW_A_HI
        EXPECT KW_A_VAL, value, code
.endmacro

; source rectangle: 3 x 2 at (1, 1), pointer $0000, stride 4
.macro BLIT_SRC
        lda #KW_F_DMA
        sta KW_FLAGS
        lda #0
        sta KW_OP1_HI                   ; width 3
        lda #3
        sta KW_OP1_LO
        lda #0
        sta KW_OP2_HI                   ; height 2
        lda #2
        sta KW_OP2_LO
        lda #$00
        sta KW_IDX_A                    ; pointer high
        sta KW_IDX_B                    ; pointer low
        lda #1
        sta KW_A_LO                     ; x
        lda #0
        sta KW_A_HI
        lda #1
        sta KW_B_LO                     ; y
        lda #4
        sta KW_B_HI                     ; stride
        lda #32
        sta KW_A_VAL
.endmacro

.macro BLIT_DST ptr, dx, flags
        .local w
        lda #flags
        sta KW_OP1_HI
        lda #>(ptr)
        sta KW_IDX_A
        lda #<(ptr)
        sta KW_IDX_B
        lda #dx
        sta KW_A_LO
        lda #0
        sta KW_A_HI
        lda #0
        sta KW_B_LO                     ; y 0
        lda #4
        sta KW_B_HI                     ; stride
        lda #64
        sta KW_A_VAL
w:      lda KW_B_HI                     ; done: $D03D reads 0
        bne w
.endmacro

.code
main:
        KW_UNLOCK_SEQ
        lda #$40                        ; mode 010 (4-bit), hires off
        sta KW_VMODE1
        lda #0
        sta KW_FLAGS
        VPOKE $0004, $12
        VPOKE $0005, $34
        VPOKE $0006, $56
        VPOKE $0007, $78
        VPOKE $0008, $9A
        VPOKE $0009, $BC
        VPOKE $000A, $DE
        VPOKE $000B, $F0
        VPOKE $1000, $F0                ; $1000-$1007
        inc KW_A_LO
        lda #$F0
        sta KW_A_VAL
        inc KW_A_LO
        sta KW_A_VAL
        inc KW_A_LO
        sta KW_A_VAL
        inc KW_A_LO
        sta KW_A_VAL
        inc KW_A_LO
        sta KW_A_VAL
        inc KW_A_LO
        sta KW_A_VAL
        inc KW_A_LO
        sta KW_A_VAL
        VPOKE $1100, $00
        VPOKE $1101, $00
        VPOKE $1104, $00
        VPOKE $1105, $00

        BLIT_SRC
        BLIT_DST $1000, 2, 3            ; XOR
        PEEKV $1000, $F0, 2
        PEEKV $1001, $D3, 3
        PEEKV $1002, $B0, 4
        PEEKV $1004, $F0, 5
        PEEKV $1005, $5B, 6
        PEEKV $1006, $30, 7

        BLIT_SRC
        BLIT_DST $1100, 0, $38          ; colour 3 transparent
        PEEKV $1100, $20, 8
        PEEKV $1101, $40, 9
        PEEKV $1104, $AB, 10
        PEEKV $1105, $C0, 11
        PASS
