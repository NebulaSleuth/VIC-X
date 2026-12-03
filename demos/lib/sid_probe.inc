; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; sid_probe: voice 3's readback ($D41B) for the combined waveforms
; triangle+sawtooth, pulse+triangle, pulse+sawtooth and all three, 256
; reads 14 cycles apart after the test bit, with interrupts off and the
; screen and sprites off (no badlines, no sprite DMA), so the reads are
; cycle-exact on any machine.
; Different SID chips and emulations give different values; the sums
; tell them apart (tools/sound/sid_probe.s measures a machine).
;
; Needs (before the include): probe_buf, 256 bytes.  Returns probe_sum
; (4 x 16 bits, low byte first) and probe_max (triangle+sawtooth's
; highest read: bit 7 set on an 8580).  Changes A, X, Y and the SID.

.proc sid_probe
        php
        sei
        lda $D015                       ; no sprites: their DMA would take cycles
        pha
        lda #0
        sta $D015
        lda $D011
        pha
        and #$EF                        ; screen off from the next frame on
        sta $D011
:       bit $D011                       ; wait for line 0
        bmi :-
:       lda $D012
        bne :-
        lda #0
        sta probe_max
        ldx #0
wave:   lda #0
        sta $D418
        sta $D40E
        lda #$12                        ; about one period in 256 reads
        sta $D40F
        lda #$00
        sta $D410
        lda #$08
        sta $D411
        lda waves,x
        ora #$08                        ; the test bit holds the accumulator at 0
        sta $D412
        lda waves,x
        sta $D412
        ldy #0
rd:     lda $D41B
        sta probe_buf,y
        iny
        bne rd
        txa
        asl
        tax
        lda #0
        sta probe_sum,x
        sta probe_sum + 1,x
        ldy #0
sum:    lda probe_buf,y
        clc
        adc probe_sum,x
        sta probe_sum,x
        bcc :+
        inc probe_sum + 1,x
:       cpx #0
        bne :+
        lda probe_buf,y
        cmp probe_max
        bcc :+
        sta probe_max
:       iny
        bne sum
        txa
        lsr
        tax
        inx
        cpx #4
        bne wave
        lda #$08
        sta $D412
        pla
        sta $D011
        pla
        sta $D015
        plp
        rts
waves:  .byte $30, $50, $60, $70
.endproc

.pushseg
.bss
probe_sum: .res 8
probe_max: .res 1
.popseg
