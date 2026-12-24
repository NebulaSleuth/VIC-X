; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t04_id_caps - ID, VERSION, capability registers, CTRL, IRQ_EN, reserved
; registers and the frame counter.
;
; Values in the VICE model with its default feature set, VIC-X v2.1:
; VERSION $02 (spec 0.2, v2), CAP_VRAM $10 (128 KB), CAP_SPR $80 and
; CAP_SPRLINE $20 (the target limits), CAP_FEAT $BF (the v1 features, bit
; 5: v2.1's frame latch, see t48, and bit 7: CAP_FEAT2 is valid, see t36) and CAP_BLIT $DF (every optional blitter
; operation of v1: bit 6 the scaled copy's start fractions, see t45, and bit
; 7 the DMA fault bit and protected lists, see t46).  With every v3 feature
; switched on (V3_ALL: v04_id_caps.s is this test again, run with
; -vicxfeat2 255 -vicxkawari) CAP_FEAT is $FF (bit 6 the Kawari front-end,
; see k01) and CAP_BLIT $FF (bit 5 the v3 pixel blitter, see t43).  CAP_XRAM
; is $00 since this run has no REU (t27 checks it with one).  On hardware
; (HW_RESULT) the REU is whatever the core's menu says, so any valid size
; passes: 0 (none, or 512 KB), 2 or 16.  The other capability values are
; the build's own there: the test only asks that they are ones a build can
; have (VRAM 8 KB to 128 KB, 1 to 128 table entries, 1 to 32 sprites a line
; and no more than entries, the three display features and FEAT2).
;
; RUN: -vicx

.include "harness.inc"

.code
main:
        VICX_UNLOCK_SEQ
        EXPECT VICX_ID0,         $56, 2
        EXPECT VICX_ID1,         $58, 3
        EXPECT VICX_VERSION,     $02, 4
        lda VICX_CAP_VRAM
        sta capvram
  .ifdef HW_RESULT
        bne :+
        FAIL 5
:       cmp #$11
        bcc :+
        FAIL 5
:
        lda VICX_CAP_XRAM
        beq @xram_ok
        cmp #2
        beq @xram_ok
        cmp #16
        beq @xram_ok
        FAIL 6
@xram_ok:
  .else
        EXPECT VICX_CAP_VRAM,    $10, 5
        EXPECT VICX_CAP_XRAM,    $00, 6
  .endif
  .ifdef HW_RESULT
        lda VICX_CAP_SPR
        bne :+
        FAIL 7
:       cmp #$81
        bcc :+
        FAIL 7
:
        lda VICX_CAP_SPRLINE
        bne :+
        FAIL 8
:       cmp #$21
        bcc :+
        FAIL 8
:       cmp VICX_CAP_SPR
        bcc :+
        beq :+
        FAIL 8
:
        lda VICX_CAP_FEAT
        and #VICX_FEAT_TILES | VICX_FEAT_BITMAP | VICX_FEAT_SPRITES | VICX_FEAT_FEAT2
        EXPECT_A VICX_FEAT_TILES | VICX_FEAT_BITMAP | VICX_FEAT_SPRITES | VICX_FEAT_FEAT2, 9
  .else
        EXPECT VICX_CAP_SPR,     $80, 7
        EXPECT VICX_CAP_SPRLINE, $20, 8
    .ifdef V3_ALL
        EXPECT VICX_CAP_FEAT,    VICX_FEAT_TILES | VICX_FEAT_BITMAP | VICX_FEAT_SPRITES | VICX_FEAT_BLITTER | VICX_FEAT_WINDOWS | VICX_FEAT_FLATCH | VICX_FEAT_KAWARI | VICX_FEAT_FEAT2, 9
        EXPECT VICX_CAP_BLIT,    $FF, 23
    .else
        EXPECT VICX_CAP_FEAT,    VICX_FEAT_TILES | VICX_FEAT_BITMAP | VICX_FEAT_SPRITES | VICX_FEAT_BLITTER | VICX_FEAT_WINDOWS | VICX_FEAT_FLATCH | VICX_FEAT_FEAT2, 9
        EXPECT VICX_CAP_BLIT,    $DF, 23
    .endif
  .endif

        ; ID and capabilities are read-only
        lda #$12
        sta VICX_ID0
        sta VICX_VERSION
        sta VICX_CAP_VRAM
        EXPECT VICX_ID0,      $56, 10
        EXPECT VICX_VERSION,  $02, 11
        EXPECT_SAME VICX_CAP_VRAM, capvram, 12

        ; CTRL: reset value 0, bits 0-4 read back, bit 7 reads 0 (bit 5 is
        ; the v2 no-badlines bit where built, see t44, and bit 6 v2.1's frame
        ; latch, see t48; both are cleared again just below)
        EXPECT VICX_CTRL, $00, 13
        lda #$FF
        sta VICX_CTRL
  .ifndef HW_RESULT
        EXPECT VICX_CTRL, $7F, 24       ; both sets have no badlines and the frame latch
  .endif
        lda VICX_CTRL
        and #$9F
        EXPECT_A $1F, 14
        lda #$00
        sta VICX_CTRL
        EXPECT VICX_CTRL, $00, 15

        ; IRQ_EN keeps bits 0-2, and bit 3 with the DMA fault bit (CAP_BLIT
        ; bit 7).  IRQ_STAT: writing 1s clears; with nothing colliding, bits
        ; 0-1 stay 0 (bit 2, start of frame, may set again)
        lda #$FF
        sta VICX_IRQ_EN
        lda VICX_CAP_BLIT
        and #VICX_BLIT_FAULT
        beq en3no
        EXPECT VICX_IRQ_EN, $0F, 16
        jmp en3ok
en3no:  EXPECT VICX_IRQ_EN, $07, 16
en3ok:
        lda #$00
        sta VICX_IRQ_EN
        lda #$07
        sta VICX_IRQ_STAT
        lda VICX_IRQ_STAT
        and #$03
        EXPECT_A $00, 17

        ; DMA_CMD: not busy
        EXPECT VICX_DMA_CMD, $00, 18

        ; CAP_BLIT: no bit is reserved any more (bits 0-4, 6 and 7 say which
        ; optional blitter operations the build has); bit 5, the v3 pixel
        ; blitter, reads as CAP_FEAT2 bit 4 does
        lda VICX_CAP_FEAT2
        and #VICX_FEAT2_PIXBLIT
        asl
        eor VICX_CAP_BLIT
        and #VICX_BLIT_PIXEL
        EXPECT_A $00, 22

        ; reserved $D06B-$D06E read $FF and ignore writes ($D05C-$D06A are
        ; the v2 and v3 registers, checked in t36-t38)
        ldx #$6B
@res:   lda #$00
        sta $D000,x
        lda $D000,x
        cmp #$FF
        beq @resok
        FAIL 19
@resok: inx
        cpx #$6F
        bne @res

        ; FRAME counts frames
        WAIT_FRAMES 1
        lda VICX_FRAME
        sta frame0
        WAIT_FRAMES 3
        lda VICX_FRAME
        sec
        sbc frame0
        EXPECT_A 3, 20

        VICX_LOCK_SEQ
        PASS

.bss
frame0: .res 1
capvram: .res 1
