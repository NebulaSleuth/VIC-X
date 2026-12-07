; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; u01_turbo_regs - the Ultimate's turbo registers in "U64 Turbo Registers"
; mode (VICE: -u64turbo 2), as measured on a C64 Ultimate.
;
; $D031 is the speed register: $00 after a reset, reads back what was
; written, with mirrors at $D071, $D0B1 and $D0F1.  $D07A puts $00 in it
; (SuperCPU "normal"), $D07B the menu's value: the speed index (9 for
; 16 MHz) with bit 7 = NOT "Badline Timing".  $D030 and $D0BC are not
; enabled in this mode and read $FF as on a VIC-II.
;
; RUN: -u64turbo 2 -u64speed 16

.include "harness.inc"

.code
main:
        EXPECT $D031, $00, 2
        EXPECT $D030, $FF, 3
        EXPECT $D0BC, $FF, 4

        lda #$85
        sta $D031
        EXPECT $D031, $85, 5
        EXPECT $D071, $85, 6
        EXPECT $D0F1, $85, 7

        lda #$00
        sta $D0B1               ; a write to a mirror acts
        EXPECT $D031, $00, 8

        lda #$83
        sta $D031
        sta $D07A               ; "normal": $00
        EXPECT $D031, $00, 9
        sta $D07B               ; "turbo": the menu's value
        EXPECT $D031, $09, 10
        sta $D0FA               ; the mirror of $D07A
        EXPECT $D031, $00, 11

        lda #1                  ; $D030 is not enabled: no effect
        sta $D030
        EXPECT $D030, $FF, 12
        EXPECT $D031, $00, 13

        PASS
