; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; d418_player.s - the video demo's sound, without VIC-X, for measuring a
; machine's SID from a recording of its output (tools/sound/d418_board.py).
;
; Same SID setup and sample timing as demos/video.s: the three voices held
; at a constant level, the registers from sid_regs.inc, one $D418 write
; every 126 cycles from a CIA 2 timer NMI.  It plays, over and over:
;
;   8192 samples   a square wave between $0F and $00 (16 samples each way):
;                  the analysis finds the start by it
;   256 x 1024     the same square wave between each value and $00
;   1024           $00
;   EXCERPT_LEN    excerpt.bin (d418_board.py: the clip mapped to one
;                  machine's levels, a gap, the same with the volume alone)
;   8192           $00
;
; The main loop makes the samples into a 256-byte ring; the NMI only plays
; them.  Runs on any C64 (PAL timing).

.segment "DATA"
.include "sid_regs.inc"                 ; sid_regs: 25 bytes; EXCERPT_LEN

SID       = $D400
TIMER_PAL = 126 - 1
EXCERPT   = $2000
ring      = $0C00

rd   = $FB                              ; NMI's read index
wr   = $FC                              ; main loop's write index
src  = $FD                              ; excerpt pointer (2)

.segment "LOADADDR"
        .word $0801

.segment "EXEHDR"
        .word @next, 2026
        .byte $9E, "2061", 0
@next:  .word 0

.segment "CODE"
start:  sei
        lda #$35                        ; KERNAL and BASIC out
        sta $01
        lda #<nmi
        sta $FFFA
        lda #>nmi
        sta $FFFB
        lda #<irq
        sta $FFFE
        lda #>irq
        sta $FFFF
        lda #$7F
        sta $DC0D
        sta $DD0D
        lda $DC0D
        lda $DD0D
        lda #0
        sta $D01A
        sta $D020
        ldx #0
:       lda #0
        sta ring,x
        inx
        bne :-
        ldx #0
:       lda sid_regs,x
        sta SID,x
        inx
        cpx #$19
        bne :-
        lda #0
        sta rd
        sta wr
        lda #TIMER_PAL
        sta $DD04
        lda #0
        sta $DD05
        lda #$81
        sta $DD0D
        lda #$11                        ; start, continuous, force load
        sta $DD0E

loop:   ; the lead-in
        lda #$0F
        sta val
        lda #<(8192 / 32)
        sta cnt
        lda #>(8192 / 32)
        sta cnt + 1
        jsr squares
        ; every value
        lda #0
        sta val
@v:     lda #<(1024 / 32)
        sta cnt
        lda #0
        sta cnt + 1
        jsr squares
        inc $D020
        inc val
        bne @v
        lda #0
        sta $D020
        ldx #<1024
        ldy #>1024
        jsr zeros
        ; the clip's sound
        lda #<EXCERPT
        sta src
        lda #>EXCERPT
        sta src + 1
@x:     ldy #0
        lda (src),y
        jsr put
        inc src
        bne :+
        inc src + 1
:       lda src
        cmp #<(EXCERPT + EXCERPT_LEN)
        bne @x
        lda src + 1
        cmp #>(EXCERPT + EXCERPT_LEN)
        bne @x
        ldx #<8192
        ldy #>8192
        jsr zeros
        jmp loop

; cnt periods of 16 x val, 16 x $00
squares:
@p:     ldx #16
:       lda val
        jsr put
        dex
        bne :-
        ldx #16
:       lda #0
        jsr put
        dex
        bne :-
        lda cnt
        bne :+
        dec cnt + 1
:       dec cnt
        lda cnt
        ora cnt + 1
        bne @p
        rts

; y * 256 + x samples of $00 (x = 0 here)
zeros:  sty cnt + 1
@z:     ldx #0
:       lda #0
        jsr put
        dex
        bne :-
        dec cnt + 1
        bne @z
        rts

; a into the ring, waiting while it is full
put:    sta tmp
:       lda wr
        sec
        sbc rd
        cmp #$F0
        bcs :-
        ldy wr
        lda tmp
        sta ring,y
        inc wr
        rts

nmi:    pha
        txa
        pha
        ldx rd
        lda ring,x
        sta SID + $18
        inc rd
        bit $DD0D
        pla
        tax
        pla
irq:    rti

.segment "DATA"
val:    .byte 0
cnt:    .word 0
tmp:    .byte 0

.segment "EXCERPT"
        .incbin "excerpt.bin"
