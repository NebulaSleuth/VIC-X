; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; sid_probe: tells a 6581 from an 8580 by voice 3's readback ($D41B) for
; triangle plus sawtooth: 256 reads 14 cycles apart after the test bit,
; with interrupts off and the screen and sprites off (no badlines, no
; sprite DMA), so the reads are cycle-exact.  The 8580's combined waveform
; reaches bit 7, the 6581's stays low (VICE: highest $F0 against $3C).
; The C64U's emulated SID cannot be told this way: its readback gives $FF.
;
; Needs (before the include): probe_buf, 256 bytes.  Returns probe_max,
; the highest read (bit 7 set on an 8580).  Changes A, Y and the SID.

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
        sta $D418
        sta $D40E
        lda #$12                        ; about one period in 256 reads
        sta $D40F
        lda #$00
        sta $D410
        lda #$08
        sta $D411
        lda #$38                        ; the test bit holds the accumulator at 0
        sta $D412
        lda #$30                        ; triangle + sawtooth
        sta $D412
        ldy #0
rd:     lda $D41B
        sta probe_buf,y
        iny
        bne rd
mx:     lda probe_buf,y
        cmp probe_max
        bcc :+
        sta probe_max
:       iny
        bne mx
        lda #$08
        sta $D412
        pla
        sta $D011
        pla
        sta $D015
        plp
        rts
.endproc

.pushseg
.bss
probe_max: .res 1
.popseg
