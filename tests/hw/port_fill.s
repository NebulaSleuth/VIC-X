; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; port_fill - the CPU writes VRAM through a port while the blitter fills
; VRAM.  Not a conformance test: it is for builds with VRAM behind a
; memory port (EXT_VRAM), where the CPU's port writes and the blitter's
; writes share one queue.  A fill keeps that queue as full as it may, a
; CPU write cannot wait, and one that finds no room is lost.
;
; One turn:
;   - 256 bytes of VRAM at AREA are cleared through port 0 (nothing runs)
;   - descriptor 0 fills the 64,000 bytes of the bitmap on layer 0 with the
;     turn's number, and is started
;   - at once the CPU writes 256 other bytes to AREA through port 0, as
;     fast as it can
;   - and reads 32 bytes of a second area written at the start, each in
;     another 8-byte block, so each read needs a block fetched while the
;     fill runs:
;       S  a byte read during the fill was wrong.  A port's fetch goes only
;          with the write queue empty, so the blitter has to stop adding to
;          it while a port waits; where it does not, the read finds no block
;          ($FF), at once or after the core has held the CPU as long as it
;          will
;   - DMA_CMD bit 7 is read (the fill should still run), then polled until
;     clear, and the 256 bytes are read back, counted:
;       L  a byte is not what was written, also when read a second time
;          with the port's address set again and sixteen cycles later: the
;          write was lost
;       E  the fill was over before the writes were: that turn shows nothing
;       F  the first read of a byte was wrong and the second right: a port
;          read that came before its block (a turbo CPU's, see
;          list_stress.s)
;
; Two phases of TURNS turns: 0 at 1 MHz, 1 with the Ultimate's turbo at
; its fastest ($D030 = 1, $D031 = $8F, after five seconds).  A line each,
; in hex:
;   Pn Lllll Eeeee Fffff Sssss
; PASS with every L, F and S at 0; else FAIL $10 + 8 * phase + (0 L, 1 F,
; 2 S) for the first that is not.  2: no DMA engine in this build; 5: the fill was
; over early in every turn of a phase, so nothing was tested.
;
; On the C64 Ultimate it takes about 12 seconds.
; In VICE (-vicx) a transfer moves its data at once, so this only checks
; the program; the board is what it is for.

.include "harness.inc"

.ifndef TURNS
  .ifdef HW_RESULT
TURNS = 200
  .else
TURNS = 8
  .endif
.endif

BITMAP  = $00000                ; layer 0: 320 x 200, 8 bits
AREA    = $1F000                ; the 256 bytes the CPU writes (low byte 0)
AREAB   = $1F400                ; 256 bytes written at the start, read during the fills

sp      = $FD                   ; 2 bytes: into the screen

.bss
cnt:    .res 2 * 8              ; a phase: L, E, F, S (16 bits each)
phase:  .res 1
cb:     .res 1                  ; the phase's offset into cnt
seq:    .res 1
want:   .res 1
left:   .res 1
savx:   .res 1

.rodata
dsc:    .byte VICX_DMA_FILL, VICX_DMA_DST_VRAM
        .dword 0, BITMAP
        .word 64000, 0, 0, 0
        .byte 0, 0, VICX_DMA_NONE       ; the fill value is written from seq
        .res 11
rowlo:  .byte <($0400 + 80), <($0400 + 120)
rowhi:  .byte >($0400 + 80), >($0400 + 120)
labels: .byte 12, 5, 6, 19              ; L E F S

.code
main:
        VICX_UNLOCK_SEQ
        lda VICX_CAP_FEAT
        and #VICX_FEAT_BLITTER
        bne :+
        FAIL 2
:
        CLEAR_SCREEN
        ldx #0
:       lda #1
        sta $D800,x
        sta $D900,x
        sta $DA00,x
        sta $DAE8,x
        inx
        bne :-
        ldx #2 * 8 - 1
        lda #0
:       sta cnt,x
        dex
        bpl :-

        ; colours 16-255 (black after a reset), so the fills show
        VICX_P0_SET VICX_PALETTE + 16 * 4, VICX_STEP_1
        ldx #16
pal:    txa
        sta VICX_P0_DATA
        asl
        asl
        sta VICX_P0_DATA
        txa
        eor #$FF
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        inx
        bne pal

        ; the second area: byte i is (i eor $5A) or 1
        VICX_P0_SET AREAB, VICX_STEP_1
        ldx #0
:       txa
        eor #$5A
        ora #$01
        sta VICX_P0_DATA
        inx
        bne :-

        LAYER_SET VICX_LAYER0, VICX_LMODE_BITMAP8, 0, BITMAP, 0, 0, 0, 320, 0
        lda #VICX_CTRL_L0 | VICX_CTRL_BGTRANS
        sta VICX_CTRL

        lda #0
        sta seq
        sta phase
        sta cb
phloop: lda phase
        beq phgo
        WAIT_FRAMES 150         ; the hold at 1 MHz after a reset is over
        WAIT_FRAMES 150
        lda #1
        sta $D030
        lda #$8F
        sta $D031
phgo:   lda #TURNS
        sta left
phturn: jsr turn
        dec left
        bne phturn
        jsr report
        lda #8
        sta cb
        inc phase
        lda phase
        cmp #2
        bne phloop

        lda #0
        sta $D031
        sta $D030

        ; the verdict
        ldx #0                  ; the phase's offset
verd:   lda cnt + 2,x           ; E = TURNS: nothing tested
        cmp #TURNS
        bne :+
        lda cnt + 3,x
        bne :+
        lda #5
        bne result
:       lda cnt,x               ; L
        ora cnt + 1,x
        beq :+
        txa
        clc
        adc #$10
        bne result
:       lda cnt + 4,x           ; F
        ora cnt + 5,x
        beq :+
        txa
        clc
        adc #$11
        bne result
:       lda cnt + 6,x           ; S
        ora cnt + 7,x
        beq :+
        txa
        clc
        adc #$12
        bne result
:       txa
        clc
        adc #8
        tax
        cpx #16
        bne verd
        lda #0
result:
.ifdef RESULT_HOOK
        jsr RESULT_HOOK
.endif
        sta DBGCART
        jmp *

; --- one turn ----------------------------------------------------------
turn:
        inc seq
        bne :+
        inc seq
:
        ; the area cleared
        VICX_P0_SET AREA, VICX_STEP_1
        lda #0
        tax
:       sta VICX_P0_DATA
        inx
        bne :-

        ; descriptor 0: the fill, its value the turn's number
        VICX_P0_SET VICX_DMADESC, VICX_STEP_1
        ldx #0
:       lda dsc,x
        cpx #VICX_D_FILL
        bne :+
        lda seq
:       sta VICX_P0_DATA
        inx
        cpx #32
        bne :--

        ; started, and the CPU's 256 writes at once
        VICX_P0_SET AREA, VICX_STEP_1
        lda #0
        sta VICX_DMA_CMD
        tax
:       txa
        eor seq
        ora #$01
        sta VICX_P0_DATA
        inx
        bne :-

        ; 32 bytes of the second area, a step of 8: a block each
        VICX_P0_SET AREAB, VICX_STEP_8
        ldy #0
rdf:    tya
        asl
        asl
        asl
        eor #$5A
        ora #$01
        sta want
        lda VICX_P0_DATA
        cmp want
        beq :+
        lda #6                  ; S
        jsr bump
:       iny
        cpy #32
        bne rdf

        lda VICX_DMA_CMD
        bmi over
        lda #2                  ; E
        jsr bump
over:   DMA_WAIT

        ; read back
        VICX_P0_SET AREA, VICX_STEP_1
        ldy #0
rdb:    tya
        eor seq
        ora #$01
        sta want
        lda VICX_P0_DATA
        cmp want
        beq rdok
        sty VICX_P0_ADDRL       ; again, the address set
        lda #.hibyte(AREA)
        sta VICX_P0_ADDRM
        lda #.bankbyte(AREA)
        sta VICX_P0_ADDRH
        ldx #16                 ; sixteen bus cycles: the block waits behind
:       bit VICX_DMA_CMD        ; up to sixteen queued writes
        dex
        bne :-
        lda VICX_P0_DATA
        cmp want
        beq first
        lda #0                  ; L
        jsr bump
        jmp back
first:  lda #4                  ; F
        jsr bump
back:   tya                     ; the port back on the next byte
        clc
        adc #1
        sta VICX_P0_ADDRL
        lda #.hibyte(AREA)
        sta VICX_P0_ADDRM
        lda #.bankbyte(AREA) | VICX_STEP_1
        sta VICX_P0_ADDRH
rdok:   iny
        bne rdb
        rts

; count: A = the counter's offset in its phase (0, 2, 4, 6).  Uses A, X.
bump:   clc
        adc cb
        tax
        inc cnt,x
        bne :+
        inc cnt + 1,x
:       rts

; the phase's line: Pn, then each counter with its letter
report: ldx phase
        lda rowlo,x
        sta sp
        lda rowhi,x
        sta sp + 1
        ldy #0
        lda #16                 ; P
        jsr putc
        lda phase
        ora #$30
        jsr putc
        lda #$20
        jsr putc
        ldx #0
rfield: lda labels,x
        jsr putc
        stx savx
        txa
        asl
        clc
        adc cb
        tax
        lda cnt + 1,x
        jsr hex2
        lda cnt,x
        jsr hex2
        ldx savx
        lda #$20
        jsr putc
        inx
        cpx #4
        bne rfield
        rts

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
