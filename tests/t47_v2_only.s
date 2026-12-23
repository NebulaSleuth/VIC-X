; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t47_v2_only - a v2.0 build, CAP_FEAT2 $A0 (maths unit and no badlines),
; treats the v3 features as a build without them does:
;   - CAP_BLIT bit 5 is clear and PIXFILL (operation 8) changes nothing
;   - layer mode bit 4 (opaque colour 0, X4) and bit 7 (hires, X1) are
;     ignored, which leaves the v1 layer
;   - a layer in an extended mode (mode bits 5-6: 2-bit bitmap X2, text and
;     1-bit bitmap X3) draws nothing
; The port offset registers are in t36.  In the VICE model the Kawari
; front-end is off as well: "VIC2" at $D03F unlocks nothing, and $D03F still
; reads as the VIC-II's unused register does.
;
; Raster splits switch layer 0 between five setups, one per band (a write
; during line L takes effect from line L+1; screenshot y = line - 16, x =
; window x + 32).  The VIC-II background is transparent and black:
;   line  10  8-bit bitmap of colour 0, mode bit 4     -> $D021 (black)
;   line  90  8-bit bitmap of colour $20, mode bit 7   -> entry $20 (C08020)
;   line 130  bytes $FF, extended mode 01 (2-bit)      -> black
;   line 170  the same, extended mode 10 (text)        -> black
;   line 210  the same, extended mode 11 (1-bit)       -> black
;
; On hardware (HW_RESULT) a build with any other CAP_FEAT2 skips the test.
;
; RUN: -vicx
; PIXEL: 100 54 000000
; PIXEL: 100 94 C08020
; PIXEL: 100 134 000000
; PIXEL: 100 174 000000
; PIXEL: 100 214 000000

.include "harness.inc"

BMP0  = $00000                  ; 8-bit bitmap, all colour 0 (stride 160)
BMPA  = $08000                  ; all colour $20
BMPF  = $10000                  ; all $FF

.code
main:
        CLEAR_SCREEN
        lda #$00
        sta $D020
        sta $D021

        VICX_UNLOCK_SEQ
        lda VICX_CAP_FEAT2
  .ifdef HW_RESULT
        cmp #VICX_FEAT2_MATH | VICX_FEAT2_NOBADL
        beq :+
        SKIP
:
  .else
        EXPECT_A VICX_FEAT2_MATH | VICX_FEAT2_NOBADL, 2
        lda VICX_CAP_FEAT
        and #VICX_FEAT_KAWARI
        EXPECT_A $00, 3
  .endif
        lda VICX_CAP_BLIT
        and #VICX_BLIT_PIXEL
        EXPECT_A $00, 4

        ; PIXFILL is not an operation here: the byte stays
        VICX_P0_SET $06000, VICX_STEP_1
        lda #$55
        sta VICX_P0_DATA
        DMA_DESC 0, VICX_DMA_PIXFILL, VICX_DMA_DST_VRAM, 0, $06000, 8, 0, 0, 0, $FF, 0, VICX_DMA_NONE
        VICX_P0_SET VICX_DMADESC + VICX_D_PIXMODE, VICX_STEP_1
        lda #VICX_PIX_8BIT
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        sta VICX_P0_DATA
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        PEEK_AT $06000
        EXPECT_A $55, 5

  .ifndef HW_RESULT
        ; the Kawari front-end's key does nothing (the VIC-II's $D03F, an
        ; unused register, reads $FF)
        VICX_LOCK_SEQ
        lda #86
        sta $D03F
        lda #73
        sta $D03F
        lda #67
        sta $D03F
        lda #50
        sta $D03F
        EXPECT $D03F, $FF, 6
        EXPECT $D03B, $FF, 7
        VICX_UNLOCK_SEQ
  .endif

        SET_PAL 0,   $20, $40, $C0
        SET_PAL $20, $C0, $80, $20
        SET_PAL $FF, $FF, $00, $FF
        SET_PAL 51,  $00, $FF, $00      ; what a 2-bit bitmap of $FF would show (bank 3, pixel 3)
        SET_PAL 63,  $FF, $FF, $00      ; and a text layer's foreground 15 in bank 3

        VICX_P0_SET BMP0, VICX_STEP_1
        lda #$00
        P0_FILL 32000
        VICX_P0_SET BMPA, VICX_STEP_1
        lda #$20
        P0_FILL 32000
        VICX_P0_SET BMPF, VICX_STEP_1
        lda #$FF
        P0_FILL 32000

        VICX_P0_SET VICX_LAYER0, VICX_STEP_1
        ldx #0
:       lda setup,x
        sta VICX_P0_DATA
        inx
        cpx #23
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
; layer setup bytes 0-22: mode and base (per band), tile base, scroll 0,
; stride 160, bank 3, text background 1, attributes at BMPF, no cursor
setup:  .byte VICX_LMODE_BITMAP8 | VICX_LMODE_OPAQUE0, $00
        .byte <BMP0, >BMP0, ^BMP0
        .byte <BMPF, >BMPF, ^BMPF
        .byte 0, 0, 0, 0
        .byte <160, >160
        .byte 3
        .byte 1
        .byte <BMPF, >BMPF, ^BMPF
        .byte 0, 255, 0, 0
lines:  .byte 10, 90, 130, 170, 210
modes:  .byte VICX_LMODE_BITMAP8 | VICX_LMODE_OPAQUE0
        .byte VICX_LMODE_BITMAP8 | VICX_LMODE_HIRES
        .byte VICX_LMODE_BITMAP2
        .byte VICX_LMODE_TEXT
        .byte VICX_LMODE_BITMAP1
base2:  .byte <BMP0, <BMPA, <BMPF, <BMPF, <BMPF
base3:  .byte >BMP0, >BMPA, >BMPF, >BMPF, >BMPF
base4:  .byte ^BMP0, ^BMPA, ^BMPF, ^BMPF, ^BMPF

.bss
frames: .res 1
