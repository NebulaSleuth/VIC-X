; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; vx80_check - VX80 (vx80/) on hardware, where nothing can be typed: its
; image (vx80/build/vx80.bin) is copied to $9000, SYS 36870 installs it and
; SYS 36864 goes to 80 columns; then text goes through CHROUT and is
; checked in VRAM through port 1 (VX80 puts the port back after each call).
; Not a conformance test.
;
;   02  80 columns did not come on (VX80 needs VIC-X v2: X1, X3, X4, X7, X8)
;   03  printed screen codes
;   04  30 lines scroll by DMA: the last one in row 23
;   05  ... and the first left on screen (line 6) in row 0
;   06  the attributes moved with their rows
;   07  row 24 cleared: a space in the current colour
;   08  DEL and INST (port offsets): "ABCD", left 3, DEL, INST, "Z": "ZBCD"
;
; It ends on a page for the screenshot: a title, the 16 colours, reverse,
; and a full-width ruler, with the border green (pass) or red (fail).

.include "harness.inc"

VX      = $9000
CHROUT  = $FFD2
MAT     = $1E000
ATR     = MAT + 2000

; port 1 to VRAM addr, no step
.macro P1AT addr
        lda #<(addr)
        sta VICX_P1_ADDRL
        lda #>(addr)
        sta VICX_P1_ADDRM
        lda #^(addr)
        sta VICX_P1_ADDRH
.endmacro

.macro VX_EXPECT addr, value, code
        P1AT addr
        EXPECT VICX_P1_DATA, value, code
.endmacro

.code
main:
        ; VX80 to $9000, exactly its size
        lda #<image
        sta $FB
        lda #>image
        sta $FC
        lda #<VX
        sta $FD
        lda #>VX
        sta $FE
        ldx #>isize
        ldy #0
@page:  lda ($FB),y
        sta ($FD),y
        iny
        bne @page
        inc $FC
        inc $FE
        dex
        bne @page
@rest:  cpy #<isize
        beq @inst
        lda ($FB),y
        sta ($FD),y
        iny
        bne @rest
@inst:  jsr VX + 6              ; install
        jsr VX                  ; 80 columns
        bcc :+
        FAIL 2
:
        ; 03: "ABC" at the top
        lda #$93
        jsr CHROUT
        ldx #s_abc - strings
        jsr say
        VX_EXPECT MAT, 1, 3
        VX_EXPECT MAT + 2, 3, 3

        ; 04-07: 30 lines, line i is the character 'A' + i in colour i & 15
        lda #$93
        jsr CHROUT
        ldx #0
@line:  txa
        and #$0F
        sta $0286
        txa
        clc
        adc #'A'
        jsr CHROUT
        lda #13
        jsr CHROUT
        inx
        cpx #30
        bne @line
        VX_EXPECT MAT + 23 * 80, $1E, 4         ; line 29: $5E, screen code $1E
        VX_EXPECT MAT, 7, 5                     ; line 6: 'G'
        VX_EXPECT ATR + 23 * 80, 13, 6
        VX_EXPECT ATR, 6, 6
        VX_EXPECT MAT + 24 * 80, $20, 7
        VX_EXPECT ATR + 24 * 80 + 79, 13, 7     ; colour 29 & 15, current

        ; 08: editing
        lda #14
        sta $0286
        lda #$93
        jsr CHROUT
        ldx #s_edit - strings
        jsr say
        VX_EXPECT MAT, 26, 8
        VX_EXPECT MAT + 1, 2, 8
        VX_EXPECT MAT + 3, 4, 8
        VX_EXPECT MAT + 4, $20, 8

        ; the page for the screenshot
        lda #$93
        jsr CHROUT
        ldx #s_title - strings
        jsr say
        ldy #0                  ; the 16 colours, each as a reversed block
@col:   lda colcode,y
        jsr CHROUT
        lda #$12
        jsr CHROUT
        ldx #s_block - strings
        jsr say
        lda #$92
        jsr CHROUT
        iny
        cpy #16
        bne @col
        lda #13
        jsr CHROUT
        lda #1
        sta $0286
        ldx #0                  ; a ruler across all 80 columns
@rul:   txa
        and #7
        clc
        adc #'0'
        jsr CHROUT
        inx
        cpx #80
        bne @rul
        PASS

; print the string at strings + X up to its 0; X and Y kept
say:    tya
        pha
@l:     lda strings,x
        beq @e
        jsr CHROUT
        inx
        bne @l
@e:     pla
        tay
        rts

.rodata
strings:
s_abc:  .byte "ABC", 0
s_edit: .byte "ABCD", $9D, $9D, $9D, $14, $94, "Z", 0   ; left 3, DEL, INST
s_title: .byte "VX80 ON VIC-X: 80 COLUMNS", 13, 13, 0
s_block: .byte "    ", 0
colcode: .byte $90, $05, $1C, $9F, $9C, $1E, $1F, $9E
         .byte $81, $95, $96, $97, $98, $99, $9A, $9B
image:  .incbin "vx80.bin", 2
isize = * - image
