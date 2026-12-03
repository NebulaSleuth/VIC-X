; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; sid_probe.s - run the video demo's SID probe (demos/lib/sid_probe.inc)
; and leave its result in memory, to measure a machine:
;
;   $C000  the four readback sums (2 bytes each, low byte first), in the
;          order triangle+sawtooth, pulse+triangle, pulse+sawtooth, all
;   $C008  triangle+sawtooth's highest read
;   $C00F  $AA when done
;
; Read the 16 bytes back with the VICE monitor or the board's REST
; readmem, and put the sums in sound/d418_levels.json under
; "probe" -> <machine>.  Build: ca65 -I ../../demos/lib, link with
; ../../demos/lib/demo.cfg.

OUT = $C000

.segment "LOADADDR"
        .word $0801

.segment "EXEHDR"
        .word @next, 2026
        .byte $9E, "2061", 0
@next:  .word 0

.segment "CODE"
        lda #0
        sta OUT + 15
        jsr sid_probe
        ldx #7
:       lda probe_sum,x
        sta OUT,x
        dex
        bpl :-
        lda probe_max
        sta OUT + 8
        lda #$AA
        sta OUT + 15
done:   jmp done

.include "sid_probe.inc"

.bss
probe_buf: .res 256
