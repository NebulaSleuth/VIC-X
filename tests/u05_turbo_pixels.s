; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; u05_turbo_pixels - the Ultimate's turbo: a write to a VIC-II colour register
; is in force from the pixel in which its CPU cycle ends, not from the next
; PHI2 cycle.
;
; At 32 CPU cycles per PHI2 cycle (four per pixel) a loop of 32 cycles
; writes two border colours 16 cycles apart, with the screen off.  PHI2 and
; the loop keep step, so the whole screen is stripes four pixels wide: two
; pixels four apart differ and two pixels eight apart are the same, at every
; one of the eight positions in a cycle.  With one colour change per PHI2
; cycle the stripes could not be narrower than eight pixels.
;
; The loop never ends: the run goes to the cycle limit and its screenshot is
; checked.
;
; RUN: -u64turbo 2
; EXIT: cycle-limit
; DIFFER: 40 10 44 10
; DIFFER: 41 10 45 10
; DIFFER: 42 10 46 10
; DIFFER: 43 10 47 10
; DIFFER: 44 10 48 10
; DIFFER: 45 10 49 10
; DIFFER: 46 10 50 10
; DIFFER: 47 10 51 10
; SAME: 40 10 48 10
; SAME: 41 10 49 10
; SAME: 42 10 50 10
; SAME: 43 10 51 10
; SAME: 44 10 52 10
; SAME: 45 10 53 10
; SAME: 46 10 54 10
; SAME: 47 10 55 10
; DIFFER: 200 150 204 150
; SAME: 200 150 208 150

.include "harness.inc"

.code
main:
        lda #$0B                ; screen off: border everywhere, no badlines
        sta $D011
        ldx #200                ; 4 s: the hold after the reset is over
@wait:  bit $D011
        bpl @wait
:       bit $D011
        bmi :-
        dex
        bne @wait

        lda #$8C                ; 32 CPU cycles per PHI2 cycle
        sta $D031
        lda #2
        ldx #5
@loop:  sta $D020               ; 4
        nop                     ; 6 x 2
        nop
        nop
        nop
        nop
        nop
        stx $D020               ; 4
        nop                     ; 3 x 2
        nop
        nop
        bit $02                 ; 3
        jmp @loop               ; 3: 32 cycles
