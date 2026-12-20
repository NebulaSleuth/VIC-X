; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; u04_turbo_speed - the Ultimate's turbo: how fast the CPU runs.
;
; A counting loop in RAM runs until a CIA 2 timer NMI 50,000 PHI2 cycles
; later, so the count is the CPU's speed against real time.  `base' is the
; count at 1 MHz with the screen off.
;
;  2      after a reset the machine stays at 1 MHz for 2^22 PHI2 cycles
;         (4.26 s) whatever $D031 says: the first count, with $D031 = $0F,
;         is the 1 MHz count
;  3-8    $D031 = 1, 3, 9, 12, 14, 15: 2, 4, 16, 32, 47 and 63 CPU cycles
;         per PHI2 cycle (the menu's 48 and 64 MHz are 47 and 63)
;  9-10   screen on, 4 MHz: with bit 7 of $D031 set the CPU does not wait
;         on badlines and gets the whole 4x; with it clear it loses the
;         badlines' cycles
;  11-12  $D031 = $80 is 1 MHz without the badline stalls; $00 is the stock
;         machine, which loses them
;  13     a read of I/O 1 ($DE00) is a C64 bus cycle: at 63 cycles per PHI2
;         a loop around one makes one turn per PHI2 cycle
;  14     CIA registers: one access per PHI2 cycle, the same loop count
;  15     the SID and the colour RAM cost no bus cycle, but four CPU cycles
;         an access at this speed instead of one (0.065 PHI2 cycles, as
;         measured on the board): a loop of 16 cycles with a read of each
;         takes 22, so it runs at 63 * 16 / 22 = 46x
;  16-17  a write to the RAM at $8000-$9FFF and at $A000-$BFFF (under the
;         BASIC ROM) is a fast cycle, as anywhere in RAM: a loop around one
;         runs at 63x
;  18     a bus cycle's write waits for BA as its read does: with the
;         screen on and no badline stalls ($8F), a loop around a write to
;         I/O 1 loses the badlines' cycles
;
; Tolerance 3 % (5 % for 13 and 14).
;
; RUN: -u64turbo 2

.include "harness.inc"

TIMER   = 50000

cnt     = $FB                   ; 24-bit loop count
savesp  = $FE

.macro SPEED value
        lda #value
        sta $D031
.endmacro

; count with $D031 = value, then expect n times `ref'
.macro RATIO value, n, code
        .local ok
        SPEED value
        jsr measure
        SPEED 0
        lda #n
        jsr check
        bcc ok
        FAIL code
ok:
.endmacro

.code
main:
        lda #$7F
        sta $DD0D               ; no CIA 2 interrupts
        lda $DD0D
        lda #<nmi
        sta $0318
        lda #>nmi
        sta $0319

        lda #$0B                ; screen off: no badlines
        sta $D011
        jsr waitframe
        jsr waitframe

        ; --- 2: the hold after a reset
        SPEED $0F
        jsr measure
        SPEED 0
        jsr save

        ldx #150                ; 3 s: the hold is over
:       jsr waitframe
        dex
        bne :-

        jsr measure             ; 1 MHz
        lda cnt
        sta ref
        lda cnt+1
        sta ref+1
        lda cnt+2               ; 50,000 / 8: 16 bits
        beq :+
        FAIL 2
:       jsr load                ; the count in the hold
        lda #1
        jsr check
        bcc :+
        FAIL 2
:
        ; --- 3-8: CPU cycles per PHI2 cycle
        RATIO $01, 2, 3
        RATIO $03, 4, 4
        RATIO $09, 16, 5
        RATIO $0C, 32, 6
        RATIO $0E, 47, 7
        RATIO $0F, 63, 8

        ; --- 9-10: badline timing at 4 MHz
        lda #$1B
        sta $D011
        jsr waitframe
        jsr waitframe
        RATIO $83, 4, 9         ; no stalls: the whole 4x
        jsr save
        SPEED $03
        jsr measure
        SPEED 0
        jsr less
        bcc :+
        FAIL 10
:
        ; --- 11-12: 1 MHz without the stalls, and the stock machine
        RATIO $80, 1, 11
        jsr save
        jsr measure
        jsr less
        bcc :+
        FAIL 12
:
        lda #$0B
        sta $D011
        jsr waitframe
        jsr waitframe

        ; --- 13-14: bus cycles
        lda #<TIMER
        sta ref
        lda #>TIMER
        sta ref+1
        SPEED $0F
        jsr measure_io1
        SPEED 0
        lda #1
        jsr check5
        bcc :+
        FAIL 13
:       SPEED $0F
        jsr measure_cia
        SPEED 0
        lda #1
        jsr check5
        bcc :+
        FAIL 14
:
        ; --- 15: SID and colour RAM reads: no bus cycle, four CPU cycles
        jsr measure_fast        ; 1 MHz
        lda cnt
        sta ref
        lda cnt+1
        sta ref+1
        SPEED $0F
        jsr measure_fast
        SPEED 0
        lda #46
        jsr check
        bcc :+
        FAIL 15
:
        ; --- 16-17: writes to the RAM at $8000-$BFFF are fast cycles
        lda #$90
        jsr ratio_wr
        bcc :+
        FAIL 16
:       lda #$B0
        jsr ratio_wr
        bcc :+
        FAIL 17
:
        ; --- 18: a bus write waits for BA
        lda #$DE
        sta wrloop+2
        SPEED $8F
        jsr measure_wr          ; screen off: one turn per PHI2 cycle
        SPEED 0
        jsr save
        lda #$1B
        sta $D011
        jsr waitframe
        jsr waitframe
        SPEED $8F
        jsr measure_wr
        SPEED 0
        jsr less
        bcc :+
        FAIL 18
:
        PASS

; a loop around a write to page A: C clear if it runs 63 times as fast at
; $D031 = $0F as at 1 MHz
ratio_wr:
        sta wrloop+2
        jsr measure_wr
        lda cnt
        sta ref
        lda cnt+1
        sta ref+1
        SPEED $0F
        jsr measure_wr
        SPEED 0
        lda #63
        jmp check

; --- count until the timer's NMI -------------------------------------------

arm:    lda #0
        sta cnt
        sta cnt+1
        sta cnt+2
        lda #<TIMER
        sta $DD04
        lda #>TIMER
        sta $DD05
        lda #$81
        sta $DD0D               ; timer A -> NMI
        lda #%00011001          ; load, one shot, start
        sta $DD0E
        rts

measure:
        tsx
        stx savesp
        jsr arm
@loop:  inc cnt
        bne @loop
        inc cnt+1
        bne @loop
        inc cnt+2
        jmp @loop

measure_io1:
        tsx
        stx savesp
        jsr arm
@loop:  lda $DE00
        inc cnt
        bne @loop
        inc cnt+1
        bne @loop
        inc cnt+2
        jmp @loop

measure_cia:
        tsx
        stx savesp
        jsr arm
@loop:  lda $DC04
        inc cnt
        bne @loop
        inc cnt+1
        bne @loop
        inc cnt+2
        jmp @loop

measure_fast:
        tsx
        stx savesp
        jsr arm
@loop:  lda $D41B
        lda $D800
        inc cnt
        bne @loop
        inc cnt+1
        bne @loop
        inc cnt+2
        jmp @loop

measure_wr:
        tsx
        stx savesp
        jsr arm
wrloop: sta $9000               ; the page is set by the caller
        inc cnt
        bne wrloop
        inc cnt+1
        bne wrloop
        inc cnt+2
        jmp wrloop

; the NMI ends the count: back to the caller of measure
nmi:    lda #$7F
        sta $DD0D
        lda $DD0D
        ldx savesp
        txs
        rts

waitframe:
:       bit $D011
        bpl :-
:       bit $D011
        bmi :-
        rts

; --- arithmetic --------------------------------------------------------------

save:   lda cnt
        sta sav
        lda cnt+1
        sta sav+1
        lda cnt+2
        sta sav+2
        rts

load:   lda sav
        sta cnt
        lda sav+1
        sta cnt+1
        lda sav+2
        sta cnt+2
        rts

; C clear if cnt is A * ref within 1/32 (check) or 1/16 (check5: about 5 %)
check5: ldx #4
        .byte $2C               ; BIT abs: skip the next instruction
check:  ldx #5
        stx shift
        sta mn
        lda #0
        sta prod
        sta prod+1
        sta prod+2
        sta ma+2
        lda ref
        sta ma
        lda ref+1
        sta ma+1
@mul:   lsr mn
        bcc @skip
        clc
        lda prod
        adc ma
        sta prod
        lda prod+1
        adc ma+1
        sta prod+1
        lda prod+2
        adc ma+2
        sta prod+2
@skip:  asl ma
        rol ma+1
        rol ma+2
        lda mn
        bne @mul

        lda prod
        sta tol
        lda prod+1
        sta tol+1
        lda prod+2
        sta tol+2
        ldx shift
@shr:   lsr tol+2
        ror tol+1
        ror tol
        dex
        bne @shr

        sec                     ; cnt >= prod - tol
        lda prod
        sbc tol
        sta lim
        lda prod+1
        sbc tol+1
        sta lim+1
        lda prod+2
        sbc tol+2
        sta lim+2
        lda cnt
        cmp lim
        lda cnt+1
        sbc lim+1
        lda cnt+2
        sbc lim+2
        bcc @bad

        clc                     ; cnt <= prod + tol
        lda prod
        adc tol
        sta lim
        lda prod+1
        adc tol+1
        sta lim+1
        lda prod+2
        adc tol+2
        sta lim+2
        lda lim
        cmp cnt
        lda lim+1
        sbc cnt+1
        lda lim+2
        sbc cnt+2
        bcc @bad
        clc
        rts
@bad:   sec
        rts

; C clear if cnt < sav - sav/64 (at least 1.5 % less)
less:   lda sav
        sta tol
        lda sav+1
        sta tol+1
        lda sav+2
        sta tol+2
        ldx #6
@shr:   lsr tol+2
        ror tol+1
        ror tol
        dex
        bne @shr
        sec
        lda sav
        sbc tol
        sta lim
        lda sav+1
        sbc tol+1
        sta lim+1
        lda sav+2
        sbc tol+2
        sta lim+2
        lda cnt
        cmp lim
        lda cnt+1
        sbc lim+1
        lda cnt+2
        sbc lim+2               ; C clear: cnt < lim
        rts

.data
ref:    .word 0
sav:    .res 3
prod:   .res 3
ma:     .res 3
tol:    .res 3
lim:    .res 3
mn:     .byte 0
shift:  .byte 0
