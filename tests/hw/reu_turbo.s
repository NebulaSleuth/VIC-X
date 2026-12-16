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
; If the cause is as above, only B counts X.  The screen says what is
; tested and has a line per case, in decimal: the fetches made (TRIED), X
; (EXTRA) and O (OTHER); below them what the two counts mean, and at the
; end the result in words.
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
tp      = $FB                   ; 2 bytes: into a text

.bss
cnt:    .res 4 * 4              ; a case: X, O (16 bits each)
rarea:  .res 24                 ; 8 guard bytes, the 8 fetched, 8 guard bytes
case:   .res 1
cb:     .res 1                  ; the case's offset into cnt
cmdv:   .res 1                  ; the command: $91, or $B1 with autoload
passes: .res 1
left:   .res 2
val:    .res 2                  ; dec5: the number
dig:    .res 1
lead:   .res 1

.rodata
rexp:   .res 8, $EE             ; rarea as it has to be after a fetch
sig:    .byte $A5, $3C, $01, $FE, $5A, $C3, $80, $7F
        .res 8, $EE
src9:   .byte $A5, $3C, $01, $FE, $5A, $C3, $80, $7F, $C9
; a case's counts: the screen row of its line (texts below), from the column of EXTRA
ROW0    = 6
COLX    = 28
rowlo:  .byte <($0400 + ROW0 * 40 + COLX), <($0400 + (ROW0 + 1) * 40 + COLX)
        .byte <($0400 + (ROW0 + 2) * 40 + COLX), <($0400 + (ROW0 + 3) * 40 + COLX)
rowhi:  .byte >($0400 + ROW0 * 40 + COLX), >($0400 + (ROW0 + 1) * 40 + COLX)
        .byte >($0400 + (ROW0 + 2) * 40 + COLX), >($0400 + (ROW0 + 3) * 40 + COLX)
p10lo:  .byte <10000, <1000, <100, <10, <1
p10hi:  .byte >10000, >1000, >100, >10, >1

; The screen: a row and its text (upper case ASCII; the top row is the verdict's).
.macro TEXT row, str
        .word $0400 + (row) * 40
        .byte str, 0
.endmacro
texts:  TEXT 2, "REU FETCH WITH TURBO: 8 BYTES ARE ASKED"
        TEXT 3, "FOR. DOES THE REU WRITE A 9TH BYTE?"
        TEXT 5, "CASE                  TRIED EXTRA OTHER"
        TEXT ROW0,     {.sprintf("A 1 MHZ, SCREEN ON    %5d", FETCHES)}
        TEXT ROW0 + 1, {.sprintf("B TURBO, SCREEN ON    %5d", 3 * FETCHES)}
        TEXT ROW0 + 2, {.sprintf("C TURBO, SCREEN OFF   %5d", 3 * FETCHES)}
        TEXT ROW0 + 3, {.sprintf("D TURBO, AUTOLOAD ON  %5d", 3 * FETCHES)}
        TEXT 11, "EXTRA: FETCHES THAT ALSO WROTE THE BYTE"
        TEXT 12, "       BEHIND THE 8, WITH THE REU'S"
        TEXT 13, "       NEXT BYTE."
        TEXT 14, "OTHER: FETCHES WITH ANOTHER WRONG BYTE."
        TEXT 16, "ALL SHOULD BE 0. TURBO IS $D031 = $8F."
        TEXT 18, "A CASE'S COUNTS APPEAR WHEN IT IS DONE."
        .word 0
; the result in words, over that last line
resok:  TEXT 18, "RESULT: NO FAULT, ALL COUNTS ARE 0.    "
        .word 0
resbad: TEXT 18, "RESULT: FAULT, NOT ALL COUNTS ARE 0.   "
        .word 0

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
        jsr legend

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
result: pha                     ; in words too
        tax
        beq :+
        lda #<resbad
        ldx #>resbad
        bne :++
:       lda #<resok
        ldx #>resok
:       sta tp
        stx tp + 1
        jsr ptext
        pla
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

        ldx case                ; the case's counts into its line: EXTRA (X), OTHER (O)
        lda rowlo,x
        sta sp
        lda rowhi,x
        sta sp + 1
        ldy #0
        ldx cb
        lda cnt,x
        sta val
        lda cnt + 1,x
        sta val + 1
        jsr dec5
        iny
        ldx cb
        lda cnt + 2,x
        sta val
        lda cnt + 3,x
        sta val + 1
        jmp dec5

; the texts onto the screen
legend: lda #<texts
        sta tp
        lda #>texts
        sta tp + 1
; the texts of the table at tp
ptext:
@row:   ldy #0
        lda (tp),y
        sta sp
        iny
        lda (tp),y
        sta sp + 1
        ora sp
        beq @end
        clc                     ; tp: behind the row's address
        lda tp
        adc #2
        sta tp
        bcc :+
        inc tp + 1
:       ldy #0
@chr:   lda (tp),y
        beq @eol
        and #$3F                ; upper case ASCII -> screen code
        sta (sp),y
        iny
        bne @chr
@eol:   iny                     ; tp: behind the 0
        tya
        clc
        adc tp
        sta tp
        bcc @row
        inc tp + 1
        bne @row
@end:   rts

; val as 5 decimal digits, leading zeros as spaces, at (sp),y.  Uses A, X; val is 0 after it.
dec5:   ldx #0
        stx lead
@dig:   lda #0
        sta dig
@sub:   sec
        lda val
        sbc p10lo,x
        pha
        lda val + 1
        sbc p10hi,x
        bcc @under
        sta val + 1
        pla
        sta val
        inc dig
        bne @sub
@under: pla
        lda dig
        ora lead
        bne @num
        cpx #4
        beq @num
        lda #$20
        bne @put
@num:   lda #1
        sta lead
        lda dig
        ora #$30
@put:   sta (sp),y
        iny
        inx
        cpx #5
        bne @dig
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

