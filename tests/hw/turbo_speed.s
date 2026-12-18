; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; turbo_speed - how fast the CPU runs at the Ultimate's turbo settings
; (hardware check, for the MiSTer core's fast CPU)
;
; Needs Turbo mode "U64 registers" (or "C128 / TurboEnable"; $D030 = 1 is
; written too).  Waits out the 2^22-cycle hold after a reset, then times the
; same RAM-only loop (256 x 256 DEX/BNE, 328,704 CPU cycles) with CIA 2's
; timers A and B chained (PHI2 cycles) at four $D031 settings, interrupts
; off, screen on:
;   line 3  $D031 = $00  1 MHz                      (about $00050400 + stalls)
;   line 4  $D031 = $0F  the top speed, badline stalls
;   line 5  $D031 = $8F  the top speed, no stalls   (16x: about $00005040)
;   line 6  $D031 = $05  8 MHz, badline stalls
; Each line: the $D031 value, then the PHI2 cycles the loop took, in hex.
; Line 8: what $D031 and $D030 read before this program wrote them.
; Result: PASS when the top speed without stalls took at most a quarter of
; the 1 MHz time (FAIL $01 otherwise).

.include "harness.inc"

pass    = $FB
ptr     = $FC                           ; and $FD
t0      = $02                           ; and $03

.bss
res:    .res 16

.code
main:
        sei
        lda $D031
        sta r031
        lda $D030
        sta r030
        CLEAR_SCREEN
        WAIT_FRAMES 150                 ; the Ultimate's hold after a reset: 4.3 s
        WAIT_FRAMES 150
        lda #1
        sta $D030

        lda #0
        sta pass
tpass:  ldx pass
        lda speeds,x
        sta $D031
        WAIT_FRAMES 2
        lda #$FF
        sta $DD04
        sta $DD05
        sta $DD06
        sta $DD07
        lda #$51                        ; B: start, load, counts A's underflows
        sta $DD0F
        lda #$11                        ; A: start, load, continuous, PHI2
        sta $DD0E
        ldy #0
@o:     ldx #0
@i:     dex
        bne @i
        dey
        bne @o
        lda #0
        sta $DD0E                       ; stops A, and with it B
        lda pass
        asl
        asl
        tax
        lda $DD04                       ; elapsed: $FFFFFFFF - the timers
        eor #$FF
        sta res,x
        lda $DD05
        eor #$FF
        sta res + 1,x
        lda $DD06
        eor #$FF
        sta res + 2,x
        lda $DD07
        eor #$FF
        sta res + 3,x
        inc pass
        lda pass
        cmp #4
        bne tpass
        lda #0
        sta $D031

        ; the lines
        lda #0
        sta pass
@line:  lda pass
        clc
        adc #3
        tax
        lda lo40,x
        sta ptr
        lda hi40,x
        sta ptr + 1
        ldy #0
        ldx pass
        lda speeds,x
        jsr hex
        iny
        lda pass
        asl
        asl
        tax
        lda res + 3,x
        jsr hex
        lda res + 2,x
        jsr hex
        lda res + 1,x
        jsr hex
        lda res,x
        jsr hex
        inc pass
        lda pass
        cmp #4
        bne @line
        lda #<($0400 + 8 * 40)
        sta ptr
        lda #>($0400 + 8 * 40)
        sta ptr + 1
        ldy #0
        lda r031
        jsr hex
        iny
        lda r030
        jsr hex

        ; the top speed without stalls (pass 2) within a quarter of 1 MHz's (pass 0)
        lda res + 1                     ; 1 MHz's cycles / 4, bits 8-23
        sta t0
        lda res + 2
        sta t0 + 1
        lsr t0 + 1
        ror t0
        lsr t0 + 1
        ror t0
        lda res + 8 + 3                 ; pass 2 under 2^24
        bne @fail
        lda res + 8 + 1                 ; ... and its bits 8-23 under that
        cmp t0
        lda res + 8 + 2
        sbc t0 + 1
        bcs @fail
        PASS
@fail:  FAIL $01

; A as two hex digits at (ptr),y; y moves on.  Keeps X.
hex:    pha
        lsr
        lsr
        lsr
        lsr
        jsr @dig
        pla
        and #$0F
@dig:   cmp #10
        bcc :+
        sbc #9                          ; screen codes 1-6: A-F
        bne @put
:       ora #$30
@put:   sta (ptr),y
        iny
        rts

speeds: .byte $00, $0F, $8F, $05
lo40:   .repeat 25, i
        .byte <($0400 + i * 40)
        .endrepeat
hi40:   .repeat 25, i
        .byte >($0400 + i * 40)
        .endrepeat
r031:   .byte 0
r030:   .byte 0
