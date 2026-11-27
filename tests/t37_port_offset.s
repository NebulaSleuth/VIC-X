; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t37_port_offset - v2 port offsets (X7): Px_ODATA reads and writes at the
; port's address + Px_OFS, every offset 0-255, the address and offset are
; left where they are, Px_DATA ignores the offset, the 18-bit wrap, the
; register space, and the two ports' independence.
;
; RUN: -vicx

.include "harness.inc"

.code
main:
        VICX_UNLOCK_SEQ
        lda VICX_CAP_FEAT2
        and #VICX_FEAT2_PORTOFS
        EXPECT_A VICX_FEAT2_PORTOFS, 2

        ; VRAM $01000-$010FF = n XOR $5A, through port 0 stepping by 1
        jsr p0_1000
        ldx #0
@fill:  txa
        eor #$5A
        sta VICX_P0_DATA
        inx
        bne @fill

        ; every offset reads its byte, and nothing moves
        jsr p0_1000
        ldx #0
@read:  stx VICX_P0_OFS
        txa
        eor #$5A
        cmp VICX_P0_ODATA
        beq @readok
        FAIL 3
@readok:
        inx
        bne @read
        EXPECT VICX_P0_ADDRL, $00, 4
        EXPECT VICX_P0_ADDRM, $10, 5
        EXPECT VICX_P0_ADDRH, VICX_STEP_1, 6
        EXPECT VICX_P0_OFS,   $FF, 7

        ; a write through ODATA lands at address + offset; nothing moves
        lda #$05
        sta VICX_P0_OFS
        lda #$AA
        sta VICX_P0_ODATA
        EXPECT VICX_P0_ADDRL, $00, 8
        EXPECT VICX_P0_ODATA, $AA, 9
        EXPECT VICX_P0_OFS,   $05, 10

        ; P0_DATA uses the address alone, and steps
        EXPECT VICX_P0_DATA,  $00 ^ $5A, 11
        EXPECT VICX_P0_ADDRL, $01, 12
        ; ODATA follows the stepped address: $01001 + 5
        EXPECT VICX_P0_ODATA, $06 ^ $5A, 13

        ; port 1 sees the write at $01005
        lda #$05
        sta VICX_P1_ADDRL
        lda #$10
        sta VICX_P1_ADDRM
        lda #VICX_STEP_0
        sta VICX_P1_ADDRH
        EXPECT VICX_P1_DATA,  $AA, 14

        ; port 1's offset is its own
        lda #$03
        sta VICX_P1_OFS
        EXPECT VICX_P1_ODATA, $08 ^ $5A, 15
        EXPECT VICX_P0_OFS,   $05, 16
        EXPECT VICX_P1_OFS,   $03, 17
        EXPECT VICX_P0_ODATA, $06 ^ $5A, 18

        ; 18-bit wrap: $3FFFF + 2 = $00001
        lda #$FF
        sta VICX_P0_ADDRL
        sta VICX_P0_ADDRM
        lda #$03 | VICX_STEP_0
        sta VICX_P0_ADDRH
        lda #$02
        sta VICX_P0_OFS
        lda #$77
        sta VICX_P0_ODATA
        EXPECT VICX_P0_ADDRL, $FF, 19
        EXPECT VICX_P0_ADDRH, $03, 20
        lda #$00
        sta VICX_P1_OFS
        lda #$01
        sta VICX_P1_ADDRL
        lda #$00
        sta VICX_P1_ADDRM
        sta VICX_P1_ADDRH
        EXPECT VICX_P1_DATA,  $77, 21

        ; the register space: palette entry 1's red at $20000 + 4
        lda #$00
        sta VICX_P0_ADDRL
        sta VICX_P0_ADDRM
        lda #$02
        sta VICX_P0_ADDRH
        lda #$04
        sta VICX_P0_OFS
        lda #$12
        sta VICX_P0_ODATA
        lda #$04
        sta VICX_P1_ADDRL
        lda #$00
        sta VICX_P1_ADDRM
        lda #$02
        sta VICX_P1_ADDRH
        EXPECT VICX_P1_DATA,  $12, 22

        ; the offset survives a relock and unlock (only a reset clears it)
        VICX_LOCK_SEQ
        VICX_UNLOCK_SEQ
        EXPECT VICX_P0_OFS,   $04, 23

        lda #$00
        sta VICX_P0_OFS
        VICX_LOCK_SEQ
        PASS

; port 0 at $01000, step 1
p0_1000:
        lda #$00
        sta VICX_P0_ADDRL
        lda #$10
        sta VICX_P0_ADDRM
        lda #VICX_STEP_1
        sta VICX_P0_ADDRH
        rts
