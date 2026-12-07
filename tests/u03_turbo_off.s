; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; u03_turbo_off - with "Turbo Control" off or manual the turbo registers are
; not there: $D030, $D031 and $D0BC read $FF as on a VIC-II and writes do
; nothing.
;
; RUN: -u64speed 16
; RUN: -u64turbo 1 -u64speed 4

.include "harness.inc"

.code
main:
        EXPECT $D030, $FF, 2
        EXPECT $D031, $FF, 3
        EXPECT $D0BC, $FF, 4
        lda #$0F
        sta $D031
        lda #$01
        sta $D030
        EXPECT $D030, $FF, 5
        EXPECT $D031, $FF, 6
        PASS
