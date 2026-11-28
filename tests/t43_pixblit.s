; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t43_pixblit - v2 pixel blitter (X5): PIXCOPY (7) and PIXFILL (8), a
; pixel at a time in VRAM, with descriptor bytes +28 (depth, raster
; operation, skip), +29 and +30 (first source and destination pixel inside
; the first byte).  The leftmost pixel is in a byte's high bits.
;
;   1  CAP_BLIT bit 5 and CAP_FEAT2 bit 4
;   2  PIXFILL 1-bit across a byte boundary; +30's unused bits ignored
;   3  PIXFILL 2-bit XOR; the fill value's unused bits ignored
;   4  PIXCOPY 4-bit from pixel 1 to pixel 0
;   5  8-bit OR and AND; +29 and +30 ignored
;   6  PIXCOPY 2-bit skipping the transparent value; PIXFILL ignores skip
;   7  2D 1-bit with strides 40 and 80
;   8  overlapping copy one pixel right: forwards smears, backwards shifts
;   9  mirror, 4-bit
;  10  width 0 does nothing; C64 RAM as either space does nothing
;  11  the destination wraps at VRAM's 128 KB
;  12  a list entry: bytes 28-30 come with it
;
; RUN: -vicx

.include "harness.inc"

LIST = $06400

; store bytes at a VRAM address
.macro POKE_V addr, v0
        VICX_P0_SET addr, VICX_STEP_1
        lda #(v0)
        sta VICX_P0_DATA
.endmacro
.macro POKE_V2 addr, v0, v1
        POKE_V addr, v0
        lda #(v1)
        sta VICX_P0_DATA
.endmacro
.macro POKE_V3 addr, v0, v1, v2
        POKE_V2 addr, v0, v1
        lda #(v2)
        sta VICX_P0_DATA
.endmacro
; run descriptor 0 and wait
.macro GO0
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
.endmacro
.macro CHECK addr, value, code
        PEEK_AT addr
        EXPECT_A value, code
.endmacro

.code
main:
        VICX_UNLOCK_SEQ
        lda VICX_CAP_BLIT                ; 1
        and #VICX_BLIT_PIXEL
        EXPECT_A VICX_BLIT_PIXEL, 2
        lda VICX_CAP_FEAT2
        and #VICX_FEAT2_PIXBLIT
        EXPECT_A VICX_FEAT2_PIXBLIT, 3

        VICX_P0_SET $06000, VICX_STEP_1
        lda #0
        P0_FILL 1280
        POKE_V $00000, 0
        POKE_V $1FFFF, 0

        ; 2. PIXFILL 1-bit, pixels 3-12 (+30 = $FB: 3)
        DMA_DESC 0, VICX_DMA_PIXFILL, VICX_DMA_DST_VRAM, 0, $06000, 10, 0, 0, 0, 1, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_1BIT, $05, $FB
        GO0
        CHECK $06000, $1F, 4
        CHECK $06001, $F8, 5
        CHECK $06002, $00, 6

        ; 3. PIXFILL 2-bit XOR, pixels 1-4, fill $FE (10) over $FF
        POKE_V3 $06010, $FF, $FF, $FF
        DMA_DESC 0, VICX_DMA_PIXFILL, VICX_DMA_DST_VRAM, 0, $06010, 4, 0, 0, 0, $FE, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_2BIT | VICX_PIX_XOR, 0, 1
        GO0
        CHECK $06010, $D5, 7
        CHECK $06011, $7F, 8
        CHECK $06012, $FF, 9

        ; 4. PIXCOPY 4-bit: source pixels 1-4 to destination pixels 0-3
        POKE_V3 $06020, $12, $34, $56
        POKE_V3 $06028, $00, $00, $99
        DMA_DESC 0, VICX_DMA_PIXCOPY, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM, $06020, $06028, 4, 0, 0, 0, 0, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_4BIT, 1, 0
        GO0
        CHECK $06028, $23, 10
        CHECK $06029, $45, 11
        CHECK $0602A, $99, 12

        ; 5. 8-bit OR, then AND (+29 and +30 ignored)
        POKE_V2 $06030, $0F, $F3
        DMA_DESC 0, VICX_DMA_PIXCOPY, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM, $06030, $06031, 1, 0, 0, 0, 0, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_8BIT | VICX_PIX_OR, 5, 7
        GO0
        CHECK $06031, $FF, 13
        POKE_V2 $06032, $3C, $F3
        DMA_DESC 0, VICX_DMA_PIXCOPY, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM, $06032, $06033, 1, 0, 0, 0, 0, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_8BIT | VICX_PIX_AND, 5, 7
        GO0
        CHECK $06033, $30, 14

        ; 6. PIXCOPY 2-bit skipping 01 (+19 = $FD): 00 01 10 11 over 10 10 10 10;
        ;    PIXFILL with the skip bit and fill = transparent still fills
        POKE_V3 $06040, $1B, $AA, $00
        DMA_DESC 0, VICX_DMA_PIXCOPY, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM, $06040, $06041, 4, 0, 0, 0, 0, $FD, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_2BIT | VICX_PIX_SKIP, 0, 0
        GO0
        CHECK $06041, $2B, 15
        DMA_DESC 0, VICX_DMA_PIXFILL, VICX_DMA_DST_VRAM, 0, $06042, 4, 0, 0, 0, 1, 1, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_2BIT | VICX_PIX_SKIP, 0, 0
        GO0
        CHECK $06042, $55, 16

        ; 7. 2D 1-bit: source pixels 6-10 of two rows 40 bytes apart to
        ;    destination pixels 2-6 of rows 80 apart
        POKE_V2 $06100, $03, $A0
        POKE_V2 $06100 + 40, $00, $FF
        DMA_DESC 0, VICX_DMA_PIXCOPY, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM | VICX_DMA_2D, $06100, $06200, 5, 2, 40, 80, 0, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_1BIT, 6, 2
        GO0
        CHECK $06200, $3A, 17
        CHECK $06201, $00, 18
        CHECK $06200 + 80, $0E, 19
        CHECK $06200 + 160, $00, 20

        ; 8. 1-bit, a row onto itself one pixel right: forwards each pixel
        ;    sees the one just written; backwards it is a shift
        POKE_V2 $06300, $80, $00
        DMA_DESC 0, VICX_DMA_PIXCOPY, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM, $06300, $06300, 8, 0, 0, 0, 0, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_1BIT, 0, 1
        GO0
        CHECK $06300, $FF, 21
        CHECK $06301, $80, 22
        POKE_V2 $06310, $80, $00
        DMA_DESC 0, VICX_DMA_PIXCOPY, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM | VICX_DMA_BACKWARD, $06310, $06310, 8, 0, 0, 0, 0, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_1BIT, 0, 1
        GO0
        CHECK $06310, $C0, 23
        CHECK $06311, $00, 24

        ; 9. mirror, 4-bit
        POKE_V2 $06320, $12, $34
        DMA_DESC 0, VICX_DMA_PIXCOPY, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM | VICX_DMA_MIRROR, $06320, $06328, 4, 0, 0, 0, 0, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_4BIT, 0, 0
        GO0
        CHECK $06328, $43, 25
        CHECK $06329, $21, 26

        ; 10. PIXFILL 1-bit, fill $FE: its bit 0 only
        POKE_V $06330, $FF
        DMA_DESC 0, VICX_DMA_PIXFILL, VICX_DMA_DST_VRAM, 0, $06330, 1, 0, 0, 0, $FE, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_1BIT, 0, 0
        GO0
        CHECK $06330, $7F, 27
        ;     width 0; C64 RAM as destination or source
        DMA_DESC 0, VICX_DMA_PIXFILL, VICX_DMA_DST_VRAM, 0, $06340, 0, 0, 0, 0, $77, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_8BIT, 0, 0
        GO0
        CHECK $06340, $00, 28
        lda #$55
        sta $3400
        DMA_DESC 0, VICX_DMA_PIXFILL, VICX_DMA_DST_C64, 0, $3400, 1, 0, 0, 0, $00, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_8BIT, 0, 0
        GO0
        EXPECT $3400, $55, 29
        DMA_DESC 0, VICX_DMA_PIXCOPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM, $3400, $06350, 1, 0, 0, 0, 0, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_8BIT, 0, 0
        GO0
        CHECK $06350, $00, 30

        ; 11. PIXFILL 1-bit from $1FFFF pixel 4, 8 pixels: wraps to $00000
        DMA_DESC 0, VICX_DMA_PIXFILL, VICX_DMA_DST_VRAM, 0, $1FFFF, 8, 0, 0, 0, 1, 0, VICX_DMA_NONE
        DMA_PIX 0, VICX_PIX_1BIT, 0, 4
        GO0
        CHECK $1FFFF, $0F, 31
        CHECK $00000, $F0, 32

        ; 12. a list: one PIXFILL entry, 4-bit, pixel 1, fill $A
        VICX_P0_SET LIST, VICX_STEP_1
        ldx #0
:       lda list,x
        sta VICX_P0_DATA
        inx
        cpx #list_end - list
        bne :-
        VICX_P0_SET VICX_DMALIST, VICX_STEP_1
        lda #<LIST
        sta VICX_P0_DATA
        lda #>LIST
        sta VICX_P0_DATA
        lda #^LIST
        sta VICX_P0_DATA
        lda #VICX_DMA_LIST
        sta VICX_DMA_CMD
        DMA_WAIT
        CHECK $06360, $0A, 33
        CHECK $06361, $00, 34
        PASS

list:   .byte VICX_DMA_PIXFILL, VICX_DMA_DST_VRAM
        .dword 0, $06360
        .word 1, 0, 0, 0
        .byte $0A, 0, $FF
        .res 7
        .byte VICX_PIX_4BIT, 0, 1, 0    ; +28-+31
        .byte $FF                       ; the end
        .res 31
list_end:
