; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; u06_turbo_snapshot - the Ultimate's turbo survives a snapshot save and load.
;
; Run 1 is in "U64 Turbo Registers" mode.  It writes $D031 and calls a trap
; at $033C where a monitor tracepoint saves a snapshot, then checks that
; $D031 reads back and, once the hold after the reset is over, that a delay
; loop timed with a CIA timer is more than twice as fast with $D031 = $83
; (4 MHz) as with $00.
;
; Run 2 starts from that snapshot with the turbo off on the command line, so
; its checks only pass if the snapshot brought the mode, $D031 and the rest
; of the hold back.  A snapshot detaches the debug cartridge, so the result
; is on the screen: the border takes the background's colour on a pass, and
; the run ends at the cycle limit with a screenshot.
;
; RUN: -u64turbo 2 -u64speed 16 -moncommands {tests}/u06_turbo_snapshot.mon
; RUN: -autostart {build}/u06_turbo_snapshot.vsf
; EXIT: cycle-limit
; SAME: 4 4 192 150

TRAP  = $033C
RESULT_HOOK = show_result

.include "harness.inc"

.code
main:
        lda #$20                ; clear the screen
        ldx #0
:       sta $0400,x
        sta $0500,x
        sta $0600,x
        sta $06E8,x
        inx
        bne :-
        lda #0
        sta $D020
        lda #5
        sta $D021
        lda #$60                ; RTS
        sta TRAP

        lda #$83
        sta $D031
        jsr TRAP                ; the snapshot

        EXPECT $D031, $83, 2
        lda #0
        sta $D031

        ldx #150                ; 3 s: the hold is over
@wait:  bit $D011
        bpl @wait
:       bit $D011
        bmi :-
        dex
        bne @wait

        jsr time                ; 1 MHz
        lda elapsed
        sta slow
        lda elapsed+1
        sta slow+1
        lda #$83
        sta $D031
        jsr time                ; 4 MHz
        lda #0
        sta $D031

        asl elapsed             ; twice the fast time < the slow time
        rol elapsed+1
        lda elapsed
        cmp slow
        lda elapsed+1
        sbc slow+1
        bcc :+
        FAIL 3
:       PASS

; a delay loop of about 25,600 CPU cycles, timed in PHI2 cycles
time:   lda #$FF
        sta $DD04
        sta $DD05
        lda #%00011001          ; load, one shot, start
        sta $DD0E
        ldy #20
        ldx #0
:       dex
        bne :-
        dey
        bne :-
        lda #0
        sta $DD0E               ; stop
        sec
        lda #$FF
        sbc $DD04
        sta elapsed
        lda #$FF
        sbc $DD05
        sta elapsed+1
        rts

; border = the background's colour on a pass, red otherwise
show_result:
        pha
        tax
        beq :+
        ldx #2
        .byte $2C
:       ldx #5
        stx $D020
        pla
        rts

.data
elapsed: .word 0
slow:    .word 0
