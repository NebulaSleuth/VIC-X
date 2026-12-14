; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; turbo_irq - which ingredient stops a program that runs in turbo with
; interrupts while VIC-X works (hardware check; found with list_stress on
; the MiSTer, 2026-12-14: its phase 6 ended in the monitor)
;
; Turbo on ($D030 = 1, $D031 = $8F: the MiSTer's "C128" turbo mode or the
; Ultimate's turbo registers), CIA 1's timer A every 2,999 cycles through
; the KERNAL's vector, and a main loop that works in RAM and checks its own
; work.  Stages of STAGE_IRQS interrupts each, one ingredient more per stage;
; the stage's digit is on the screen's second line before the stage starts,
; so a stop shows where:
;   1  the timer interrupt and RAM work alone (nothing of VIC-X is used)
;   2  + VIC-X's frame interrupt
;   3  + a fill of VRAM (a background transfer) started again and again
;   4  + a copy of 256 bytes from C64 RAM to VRAM (the CPU is held)
;   5  as 4 with the copy started and the work going on without waiting
; Result: PASS, or FAIL $10 + stage when the work's check failed there.

.include "harness.inc"

STAGE_IRQS = 1500

.bss
irqs:   .res 2
work:   .res 256
stage:  .res 1
sum:    .res 1

.code
main:
        sei
        VICX_UNLOCK_SEQ
        WAIT_FRAMES 150
        WAIT_FRAMES 150
        lda #1
        sta $D030
        lda #$8F
        sta $D031

        lda #1
        sta stage
stloop: lda stage
        ora #$30
        sta $0400 + 40
        lda #0
        sta irqs
        sta irqs + 1
        tax
:       sta work,x
        inx
        bne :-
        sta sum
        jsr irqon

turn:   lda stage
        cmp #3
        bcc @work
        beq @fill
        ; stages 4 and 5: 256 bytes from C64 RAM ($C000) to VRAM $10000
        jsr dsc_copy
        lda stage
        cmp #5
        beq @work               ; 5: no wait
@w4:    lda VICX_DMA_CMD
        bmi @w4
        jmp @work
@fill:  jsr dsc_fill

        ; the work: every byte of work goes up by one, and so does sum
@work:  ldx #0
:       inc work,x
        inx
        bne :-
        inc sum
        ldx #0
        lda sum
:       cmp work,x
        bne bad
        inx
        bne :-
:       lda VICX_DMA_CMD        ; the engine idle before the next start
        bmi :-

        lda irqs + 1
        cmp #>STAGE_IRQS
        bcc turn
        lda irqs
        cmp #<STAGE_IRQS
        bcc turn

        jsr irqoff
        inc stage
        lda stage
        cmp #6
        bne stloop
        lda #0
        sta $D031
        sta $D030
        PASS

bad:    jsr irqoff
        lda #0
        sta $D031
        sta $D030
        lda stage
        cmp #1
        bne :+
        FAIL $11
:       cmp #2
        bne :+
        FAIL $12
:       cmp #3
        bne :+
        FAIL $13
:       cmp #4
        bne :+
        FAIL $14
:       FAIL $15

; descriptor 0: fill 4,096 bytes of VRAM at $08000 with $55, started
dsc_fill:
        VICX_P0_SET VICX_DMADESC, VICX_STEP_1
        ldx #0
:       lda fill_d,x
        sta VICX_P0_DATA
        inx
        cpx #32
        bne :-
        lda #0
        sta VICX_DMA_CMD
        rts

; descriptor 0: copy 256 bytes from C64 RAM $C000 to VRAM $10000, started
dsc_copy:
        VICX_P0_SET VICX_DMADESC, VICX_STEP_1
        ldx #0
:       lda copy_d,x
        sta VICX_P0_DATA
        inx
        cpx #32
        bne :-
        lda #0
        sta VICX_DMA_CMD
        rts

irqon:  sei
        lda #<irq
        sta $0314
        lda #>irq
        sta $0315
        lda #$7F
        sta $DC0D
        lda $DC0D
        lda #<2999
        sta $DC04
        lda #>2999
        sta $DC05
        lda #$11
        sta $DC0E
        lda #$81
        sta $DC0D
        lda #$07
        sta VICX_IRQ_STAT
        lda #0
        ldx stage
        cpx #2
        bcc :+
        lda #VICX_IRQ_FRAME
:       sta VICX_IRQ_EN
        cli
        rts

irqoff: sei
        lda #$7F
        sta $DC0D
        lda $DC0D
        lda #0
        sta VICX_IRQ_EN
        lda #$31
        sta $0314
        lda #$EA
        sta $0315
        rts

; as list_stress's handler: a music player's worth of SID writes
irq:    lda $DC0D
        lda VICX_IRQ_STAT
        and #VICX_IRQ_FRAME
        beq :+
        sta VICX_IRQ_STAT
:       ldx #24
        lda #0
:       sta $D400,x
        sta $D420,x
        dex
        bpl :-
        inc irqs
        bne :+
        inc irqs + 1
:       jmp $EA81

.rodata
fill_d: .byte VICX_DMA_FILL, VICX_DMA_DST_VRAM
        .byte 0, 0, 0, 0                ; source
        .byte $00, $80, $00, 0          ; destination $08000
        .word 4096, 0, 0, 0             ; length, height, strides
        .byte $55, 0, VICX_DMA_NONE
        .res 11, 0
copy_d: .byte VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM
        .byte $00, $C0, $00, 0          ; source $C000
        .byte $00, $00, $01, 0          ; destination $10000
        .word 256, 0, 0, 0
        .byte 0, 0, VICX_DMA_NONE
        .res 11, 0
