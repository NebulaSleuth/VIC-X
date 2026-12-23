; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; k02_kawari_ports - the Kawari front-end's ports and overlay
; (notes/v3-plan.md sections 8.2-8.3): port A and B auto-increment,
; decrement and none, the wrap at 64 KB, IDX as an offset that the step
; leaves alone, both ports reaching the same VMEM (VIC-X VRAM $00000-$0FFFF,
; checked through VIC-X afterwards), and the overlay: the magic, version,
; CAP, variant and chip model, read-only bytes, a stored byte, the palette
; scaled from 6 bits (read back as 6 bits, and as 8 bits through VIC-X), and
; the overlay reached by the low byte whatever the high byte is.
;
; RUN: -vicx -vicxfeat2 255 -vicxkawari

.include "harness.inc"

.code
main:
        KW_UNLOCK_SEQ

        ; port A, auto-increment: 3 bytes at $1234
        lda #$34
        sta KW_A_LO
        lda #$12
        sta KW_A_HI
        lda #KW_F_INC_A
        sta KW_FLAGS
        lda #$11
        sta KW_A_VAL
        lda #$22
        sta KW_A_VAL
        lda #$33
        sta KW_A_VAL
        EXPECT KW_A_LO, $37, 2
        EXPECT KW_A_HI, $12, 3

        ; port B, auto-decrement, reading them back from $1236 down
        lda #$36
        sta KW_B_LO
        lda #$12
        sta KW_B_HI
        lda #KW_F_DEC_B
        sta KW_FLAGS
        EXPECT KW_B_VAL, $33, 4
        EXPECT KW_B_VAL, $22, 5
        EXPECT KW_B_VAL, $11, 6
        EXPECT KW_B_LO, $33, 7

        ; function 0: no step
        lda #0
        sta KW_FLAGS
        lda #$35
        sta KW_A_LO
        EXPECT KW_A_VAL, $22, 8
        EXPECT KW_A_VAL, $22, 9
        EXPECT KW_A_LO, $35, 10

        ; IDX: the access at address + IDX, the address unchanged
        lda #$34
        sta KW_A_LO
        lda #2
        sta KW_IDX_A
        EXPECT KW_A_VAL, $33, 11
        EXPECT KW_A_LO, $34, 12
        lda #KW_F_INC_A                 ; with a step: address + 1, IDX kept
        sta KW_FLAGS
        EXPECT KW_A_VAL, $33, 13
        EXPECT KW_A_LO, $35, 14
        EXPECT KW_IDX_A, $02, 15
        lda #0
        sta KW_IDX_A

        ; the wrap at 64 KB
        lda #$FF
        sta KW_A_LO
        sta KW_A_HI
        lda #$5A
        sta KW_A_VAL
        EXPECT KW_A_LO, $00, 16
        EXPECT KW_A_HI, $00, 17

        ; overlay: magic, version 1.16, CAP $8A, variant, chip model
        lda #KW_F_OVERLAY
        sta KW_FLAGS
        lda #0
        sta KW_A_HI
        sta KW_A_LO
        EXPECT KW_A_VAL, 86, 20
        lda #3
        sta KW_A_LO
        EXPECT KW_A_VAL, 50, 21
        lda #KW_OV_VERSION
        sta KW_A_LO
        EXPECT KW_A_VAL, 1, 22
        lda #KW_OV_VERSION+1
        sta KW_A_LO
        EXPECT KW_A_VAL, 16, 23
        lda #KW_OV_CAP
        sta KW_A_LO
        EXPECT KW_A_VAL, $8A, 24
        lda #KW_OV_VARIANT
        sta KW_A_LO
        EXPECT KW_A_VAL, 'V', 25
        lda #KW_OV_VARIANT+4            ; "VICX2": five letters, an unknown
        sta KW_A_LO                     ; board to Kawari's tools
        EXPECT KW_A_VAL, '2', 26
        lda #KW_OV_VARIANT+5
        sta KW_A_LO
        EXPECT KW_A_VAL, 0, 45
        lda #$1F                        ; chip model: PAL here, 6569R3
        sta KW_A_LO
        EXPECT KW_A_VAL, 1, 27
        lda #0                          ; read-only
        sta KW_A_VAL
        EXPECT KW_A_VAL, 1, 28
        lda #$A0                        ; a stored byte (luma 0)
        sta KW_A_LO
        lda #$2B
        sta KW_A_VAL
        EXPECT KW_A_VAL, $2B, 29
        ; the palette: entry 1 R = 63, G = 32, B = 1, spare $77
        lda #KW_OV_PALETTE+4
        sta KW_A_LO
        lda #KW_F_OVERLAY | KW_F_INC_A
        sta KW_FLAGS
        lda #$FF                        ; bits 6-7 ignored: 63
        sta KW_A_VAL
        lda #32
        sta KW_A_VAL
        lda #1
        sta KW_A_VAL
        lda #$77
        sta KW_A_VAL
        lda #KW_F_OVERLAY
        sta KW_FLAGS
        lda #KW_OV_PALETTE+4
        sta KW_A_LO
        EXPECT KW_A_VAL, 63, 30
        ; the overlay is reached by the low byte, whatever the high byte
        lda #$80
        sta KW_A_HI
        lda #KW_OV_PALETTE+5
        sta KW_A_LO
        EXPECT KW_A_VAL, 32, 31
        lda #KW_OV_PALETTE+7
        sta KW_A_LO
        EXPECT KW_A_VAL, $77, 32
        lda #0                          ; VMEM $8000 untouched by all that
        sta KW_FLAGS
        sta KW_A_LO
        lda #$C3
        sta KW_A_VAL

        ; through VIC-X: the same VRAM, and the palette in 8 bits
        lda #KW_F_RELOCK
        sta KW_FLAGS
        VICX_UNLOCK_SEQ
        VICX_P0_SET $01234, VICX_STEP_1
        EXPECT VICX_P0_DATA, $11, 40
        EXPECT VICX_P0_DATA, $22, 41
        EXPECT VICX_P0_DATA, $33, 42
        VICX_P0_SET $0FFFF, 0
        EXPECT VICX_P0_DATA, $5A, 43
        VICX_P0_SET $08000, 0
        EXPECT VICX_P0_DATA, $C3, 44
        VICX_P0_SET VICX_PALETTE + 4, VICX_STEP_1
        EXPECT VICX_P0_DATA, $FF, 45    ; 63 -> 255
        EXPECT VICX_P0_DATA, $82, 46    ; 32 -> 130
        EXPECT VICX_P0_DATA, $04, 47    ; 1 -> 4
        PASS
