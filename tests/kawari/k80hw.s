; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; k80hw - Kawari's 80-column driver in one program, for hardware with no
; drive holding the driver (tests/hw/run_kawari_mister.py): copies the
; driver (80col-51200.prg, built by tests/run-kawari.py) to $C800, starts
; it as its loader's SYS 51200 does, with ?"kawari and RETURN waiting in
; the keyboard buffer (the driver goes on to READY, not back here), so the
; screenshot shows a line typed and printed in 80 columns.  Built with
; -u __EXEHDR__ (SYS 2061).

DRIVER  = $C800
KEYD    = $0277
NDX     = $C6

.code
        ldy #0
        ldx #8                          ; 2 KB: the driver and a little more
copy:   lda driver,y
dst:    sta DRIVER,y
        iny
        bne copy
        inc copy+2
        inc dst+2
        dex
        bne copy
        ldx #nkeys - 1
@key:   lda keys,x
        sta KEYD,x
        dex
        bpl @key
        lda #nkeys
        sta NDX
        jmp DRIVER

.rodata
keys:   .byte "?", $22, "kawari", 13    ; (cl65 -t c64: lower case is PETSCII letters)
nkeys = * - keys
driver: .incbin "80col-51200.prg", 2
