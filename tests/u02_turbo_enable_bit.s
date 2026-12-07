; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; u02_turbo_enable_bit - the Ultimate's turbo registers in "TurboEnable Bit"
; mode with "SuperCPU Detect" on (VICE: -u64turbo 3 -u64scpu), as measured
; on a C64 Ultimate.
;
; $D030 bit 0 is the enable bit (the other bits read 1), off after a reset.
; Setting it puts the menu's value in $D031: index 9 for 16 MHz, bit 7 set
; since "Badline Timing" is disabled here.  Setting it again changes
; nothing.  Clearing it clears $D031.  $D0BC answers the SuperCPU detection
; with $01, at every address with the low six bits $3C; $D0BD reads $FF.
;
; RUN: -u64turbo 3 -u64speed 16 +u64badlines -u64scpu

.include "harness.inc"

.code
main:
        EXPECT $D030, $FE, 2
        EXPECT $D031, $00, 3

        lda #1
        sta $D030
        EXPECT $D030, $FF, 4
        EXPECT $D031, $89, 5

        lda #$02
        sta $D031
        lda #1
        sta $D030               ; already set: $D031 stays
        EXPECT $D031, $02, 6

        lda #0
        sta $D030
        EXPECT $D030, $FE, 7
        EXPECT $D031, $00, 8

        EXPECT $D0BC, $01, 9
        EXPECT $D0FC, $01, 10
        EXPECT $D0BD, $FF, 11

        PASS
