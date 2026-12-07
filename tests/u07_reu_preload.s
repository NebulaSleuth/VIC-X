; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; u07_reu_preload - the Ultimate's "REU Preload" with an offset in VICE:
; -reupreload puts a file of any length into the REU's memory at power-on,
; -reupreloadoffset says where (in KiB).
;
; The file is this test's own PRG, at 128 KB.  The REU's bytes from $020000
; are then the load address $0801 and the program as it is in memory from
; $0801.
;
; RUN: -reu -reusize 512 -reupreload {build}/u07_reu_preload.prg -reupreloadoffset 128

.include "harness.inc"

REC = $DF00

.code
main:
        lda #<buf               ; 32 bytes from the REU at $020000
        sta REC+2
        lda #>buf
        sta REC+3
        lda #$00
        sta REC+4
        sta REC+5
        lda #$02
        sta REC+6
        lda #32
        sta REC+7
        lda #0
        sta REC+8
        sta REC+9
        sta REC+10
        lda #$91                ; execute now: REU -> C64
        sta REC+1

        EXPECT buf, $01, 2
        EXPECT buf+1, $08, 3
        ldx #29
:       lda buf+2,x
        cmp $0801,x
        beq :+
        FAIL 4
:       dex
        bpl :--

        PASS

.bss
buf:    .res 32
