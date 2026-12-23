; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; k01_kawari_unlock - the Kawari front-end (notes/v3-plan.md section 8.1):
; CAP_FEAT bit 6; $D02F-$D03E stock ($FF) while locked; the "VIC2" key at
; $D03F, a wrong byte restarting it; Kawari's detection (write 0 to $D03F,
; read 0); VIDEO_MEM_FLAGS reading back without bits 4 and 7; the relock;
; no decode at the mirrors; and the two unlocks excluding each other.
;
; RUN: -vicx -vicxfeat2 255 -vicxkawari

.include "harness.inc"

.code
main:
        ; CAP_FEAT bit 6, read through VIC-X
        VICX_UNLOCK_SEQ
        lda VICX_CAP_FEAT
        and #VICX_FEAT_KAWARI
        EXPECT_A VICX_FEAT_KAWARI, 2
        VICX_LOCK_SEQ

        ; locked: stock, unused VIC-II registers read $FF
        EXPECT KW_VMODE1, $FF, 3
        EXPECT KW_OP1_HI, $FF, 4

        ; a wrong byte restarts the key; then the key unlocks
        lda #86
        sta KW_FLAGS
        lda #73
        sta KW_FLAGS
        lda #99
        sta KW_FLAGS
        lda #67
        sta KW_FLAGS
        lda #50
        sta KW_FLAGS
        EXPECT KW_VMODE1, $FF, 5
        lda #86                         ; "V" again starts a new key
        sta KW_FLAGS
        lda #86
        sta KW_FLAGS
        lda #73
        sta KW_FLAGS
        lda #67
        sta KW_FLAGS
        lda #50
        sta KW_FLAGS

        ; Kawari's detection: write 0, read 0
        lda #0
        sta KW_FLAGS
        EXPECT KW_FLAGS, $00, 6
        EXPECT KW_VMODE1, $00, 7
        ; flags read back, bit 4 (persist busy) never set
        lda #$7F
        sta KW_FLAGS
        EXPECT KW_FLAGS, $6F, 8
        lda #0
        sta KW_FLAGS
        ; VIDEO_MODE1/2 read back
        lda #$5A
        sta KW_VMODE2
        EXPECT KW_VMODE2, $5A, 9
        lda #0
        sta KW_VMODE2
        ; SPI status: flash and saves locked
        EXPECT KW_SPI, $20, 10
        ; not at the mirror $D077
        lda #$A5
        sta $D077                       ; mirror of $D037: stock, no effect
        EXPECT KW_VMODE1, $00, 11

        ; while Kawari is unlocked the VIC-X key does nothing
        lda #$12                        ; VIC-X locked: $D040 mirrors $D000
        sta $D000
        VICX_UNLOCK_SEQ
        EXPECT VICX_ID0, $12, 12

        ; relock (bit 7): stock again
        lda #KW_F_RELOCK
        sta KW_FLAGS
        EXPECT KW_VMODE1, $FF, 13

        ; with VIC-X unlocked the Kawari key does nothing
        VICX_UNLOCK_SEQ
        EXPECT VICX_ID0, $56, 14
        KW_UNLOCK_SEQ
        EXPECT KW_VMODE1, $FF, 15
        VICX_LOCK_SEQ

        ; and once VIC-X is locked again, it unlocks
        KW_UNLOCK_SEQ
        EXPECT KW_VMODE1, $00, 16
        PASS
