; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; reu_turbo - an REU fetch with the Ultimate's turbo on: does it move the
; bytes asked for and no more?  Not a conformance test, and nothing of
; VIC-X is used: it runs on any core with an REU and the turbo registers.
;
; Found with list_stress.s on the C64U: at $D031 = $8F about one fetch of 8
; bytes in a thousand also wrote the byte after its buffer, with the REU's
; next byte.  What this test is for: a second transfer of one byte, started
; by the same write to $DF01 (the REU's registers are left at "one byte, at
; the next addresses" after a transfer without autoload), which the turbo
; engine still holds on the bus when the first transfer ends because the
; VIC-II took the bus (BA) in the cycle of the write.
;
; 9 bytes are stashed at REU $000100: 8 to fetch and a marker, $C9.  A fetch
; sets 24 bytes of RAM to $EE, fetches the 8 into the middle and compares
; all 24.  Counted per case:
;   X  only the byte after the 8 is wrong, and it is the marker
;   O  anything else
; Cases, FETCHES fetches a pass:
;   A  1 MHz, screen on, one pass
;   B  turbo, screen on (badlines: BA goes low 25 times a frame), 3 passes
;   C  turbo, screen off (no badlines), 3 passes
;   D  turbo, screen on, autoload (command $B1: a second transfer would
;      fetch the same 8 bytes again and leave no trace), 3 passes
; If the cause is as above, only B counts X.  A line per case, in hex:
;   c Xxxxx Ooooo
; PASS with all at 0; else FAIL $10 + 2 * case + (0 X, 1 O) for the first
; that is not.  4: the REU does not give back what was stashed.
;
; Writes the REU's memory at $000100-$000108.  On the C64 Ultimate it takes
; about 25 seconds.
; RUN: -reu -reusize 16384

.include "harness.inc"

.ifndef FETCHES
  .ifdef HW_RESULT
FETCHES = 20000
  .else
FETCHES = 2000
  .endif
.endif

XSIG    = $000100

sp      = $FD                   ; 2 bytes: into the screen

.bss
cnt:    .res 4 * 4              ; a case: X, O (16 bits each)
rarea:  .res 24                 ; 8 guard bytes, the 8 fetched, 8 guard bytes
case:   .res 1
cb:     .res 1                  ; the case's offset into cnt
cmdv:   .res 1                  ; the command: $91, or $B1 with autoload
passes: .res 1
left:   .res 2

.rodata
rexp:   .res 8, $EE             ; rarea as it has to be after a fetch
sig:    .byte $A5, $3C, $01, $FE, $5A, $C3, $80, $7F
        .res 8, $EE
src9:   .byte $A5, $3C, $01, $FE, $5A, $C3, $80, $7F, $C9
rowlo:  .byte <($0400 + 80), <($0400 + 120), <($0400 + 160), <($0400 + 200)
rowhi:  .byte >($0400 + 80), >($0400 + 120), >($0400 + 160), >($0400 + 200)

.code
main:
        CLEAR_SCREEN
        ldx #0
:       lda #1
        sta $D800,x
        sta $D900,x
        sta $DA00,x
        sta $DAE8,x
        inx
        bne :-
        ldx #4 * 4 - 1
        lda #0
:       sta cnt,x
        dex
        bpl :-

        ; the 9 bytes stashed
        lda #<src9
        sta $DF02
        lda #>src9
        sta $DF03
        jsr reuaddr
        lda #9
        sta $DF07
        lda #$90                ; C64 -> REU, now
        sta $DF01
        lda #$91
        sta cmdv
        lda #0
        sta cb
        jsr fetch
        lda cnt
        ora cnt + 2
        beq :+
        FAIL 4
:
        ; A: 1 MHz
        lda #0
        sta case
        lda #1
        jsr run

        WAIT_FRAMES 150         ; the hold at 1 MHz after a reset is over
        WAIT_FRAMES 150
        lda #1
        sta $D030
        lda #$8F
        sta $D031

        ; B: turbo, screen on
        inc case
        lda #3
        jsr run

        ; C: turbo, screen off
        lda #$0B
        sta $D011
        WAIT_FRAMES 2
        inc case
        lda #3
        jsr run
        lda #$1B
        sta $D011

        ; D: turbo, screen on, autoload
        lda #$B1
        sta cmdv
        inc case
        lda #3
        jsr run

        lda #0
        sta $D031
        sta $D030

        ldx #0                  ; the verdict: the first count that is not 0
verd:   lda cnt,x
        ora cnt + 1,x
        bne bad
        inx
        inx
        cpx #4 * 4
        bne verd
        lda #0
        beq result
bad:    txa
        lsr
        clc
        adc #$10
result:
.ifdef RESULT_HOOK
        jsr RESULT_HOOK
.endif
        sta DBGCART
        jmp *

; A passes of FETCHES fetches for the case, then its line
run:    sta passes
        lda case
        asl
        asl
        sta cb
rpass:  lda #<FETCHES
        sta left
        lda #>FETCHES
        sta left + 1
rloop:  jsr fetch
        lda left
        bne :+
        dec left + 1
:       dec left
        lda left
        ora left + 1
        bne rloop
        dec passes
        bne rpass

        ldx case
        lda rowlo,x
        sta sp
        lda rowhi,x
        sta sp + 1
        ldy #0
        txa
        clc
        adc #1                  ; A-D
        jsr putc
        lda #$20
        jsr putc
        lda #24                 ; X
        jsr putc
        ldx cb
        lda cnt + 1,x
        jsr hex2
        lda cnt,x
        jsr hex2
        lda #$20
        jsr putc
        lda #15                 ; O
        jsr putc
        lda cnt + 3,x
        jsr hex2
        lda cnt + 2,x
        jsr hex2
        rts

; the REU's address, length (8) and address control
reuaddr:
        lda #.lobyte(XSIG)
        sta $DF04
        lda #.hibyte(XSIG)
        sta $DF05
        lda #.bankbyte(XSIG)
        sta $DF06
        lda #8
        sta $DF07
        lda #0
        sta $DF08
        sta $DF0A
        rts

; one fetch, checked and counted.  Uses A, X, Y.
fetch:  ldy #23
        lda #$EE
:       sta rarea,y
        dey
        bpl :-
        lda #<(rarea + 8)
        sta $DF02
        lda #>(rarea + 8)
        sta $DF03
        jsr reuaddr
        lda cmdv
        sta $DF01
        ldy #23
:       lda rarea,y
        cmp rexp,y
        bne wrong
        dey
        bpl :-
        rts
wrong:  cpy #16                 ; the byte after the 8, and the marker in it?
        bne other
        cmp #$C9
        bne other
        ldy #15                 ; and nothing else
:       lda rarea,y
        cmp rexp,y
        bne other
        dey
        bpl :-
        lda #0                  ; X
        beq bump
other:  lda #2                  ; O
bump:   clc
        adc cb
        tax
        inc cnt,x
        bne :+
        inc cnt + 1,x
:       rts

hex2:   pha
        lsr
        lsr
        lsr
        lsr
        jsr hex1
        pla
        and #$0F
hex1:   cmp #10
        bcc :+
        sbc #9                  ; A-F: screen codes 1-6
        bne putc
:       ora #$30
putc:   sta (sp),y
        iny
        rts
