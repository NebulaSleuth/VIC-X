; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; list_stress - a list uploaded from C64 RAM and run at once, many times
; over, as a game draws a frame.  Not a conformance test: it looks for a
; list fetch (or a port read) that does not see what a transfer finished
; just before it wrote, which the engine's write queue must never allow.
;
; One turn:
;   - n (1-43, another each turn) descriptors are staged in C64 RAM, each a
;     2D copy of a 24x28 block XRAM -> VRAM into its own cell of a bitmap
;     on layer 0, then a terminator ($FF).  The block's bytes are all `seq',
;     which is another value each turn.
;   - the CPU clears the last pixel of all 43 cells through port 0
;   - descriptor 0 copies the n + 1 entries C64 RAM -> VRAM (the two list
;     buffers of a double-buffered game, $1C900 and $1E000, in turn)
;   - DMA_CMD bit 7 is polled until clear; the list address is set; the list
;     is started
;   - in phases 1 and 3 the CPU fetches 8 bytes from the REU four times
;     while the list runs, and compares them
;   - DMA_CMD bit 7 is polled until clear; then the checks, counted:
;       D  a cell below n whose last pixel is not seq: a descriptor did not
;          run, or ran with an older turn's source
;       O  a cell from n up whose last pixel is not 0: the list ran past
;          its terminator into an older turn's entries
;       U  the list as it is in VRAM now differs from what was staged (the
;          source's middle byte of each entry, read through port 0 stepping
;          by 32, and the terminator), also when read a second time with
;          the port's address set again
;       R  a REU fetch during the list gave other bytes, or changed one of
;          the 8 bytes before or after the 8 it was to fetch
;       F  a read for D, O or U gave a wrong byte and a second read, with
;          the address set again and sixteen cycles later, the right one:
;          VRAM is right, the port's first answer was not
;     D or O with U = 0 is a list fetch that read stale VRAM; U is an upload
;     that did not arrive; F alone is a port read that came too early.
; Both layers are on (an 8-bit bitmap and 8x8 8-bit tiles), so the display
; fetches all the while.  The list buffers start as $FF, so a list that
; misses its terminator ends at the next one instead of running through all
; of VRAM.
;
; Eight phases of ITERS turns: 0 at 1 MHz, 1 the same with the REU fetches,
; 2 and 3 as 0 and 1 with the Ultimate's turbo at its fastest ($D030 = 1,
; $D031 = $8F; a wait of five seconds first, the machine holds 1 MHz for a
; while after a reset).  4 to 7 are 0 to 3 again with interrupts on, as a
; game with a music player has them: VIC-X's frame interrupt and CIA 1's
; timer A every 2,999 cycles (so they land anywhere in a turn), and a
; handler that reads CIA 1's and VIC-X's status, acknowledges the frame
; interrupt at $D04A and writes 25 registers of each SID ($D400, $D420); it
; touches no port, DMA or REU register.  In those phases the CPU also works
; in RAM for a while after it has started the list.  A line per phase, in
; hex:
;   Pn Ddddd Ooooo Uuuuu Rrrrr Fffff Sssss
; S is how often a loop around a read of FRAME ran in one frame (about 12
; times the 1 MHz figure in turbo: every read is a bus cycle).
; PASS with every D, O, U, R and F at 0; else FAIL $10 + 8 * phase + (0 D,
; 1 O, 2 U, 3 R, 4 F) for the first that is not.  2: no lists in this build,
; 3: no XRAM, 4: the REU does not give back what was stashed, 6: no
; interrupt came in phases 4 to 7.  A last line has the interrupts counted
; (I) and, for the first REU fetch counted in R, which of the 24 bytes was
; wrong (G: its number from 1, 9 to 16 being the fetched ones, then the byte).
;
; Writes XRAM (the REU's memory) at $000100 and $010000-$04FFFF.  On the
; C64 Ultimate the eight phases take about 85 seconds (a counter stops at
; $FFFF).
; In VICE (-vicx -reu -reusize 16384) a transfer moves its data at once, so
; this only checks the program; the board is what it is for.

.include "harness.inc"

.ifndef ITERS
  .ifdef HW_RESULT
ITERS = 1000
  .else
ITERS = 40
  .endif
.endif

MAXN    = 43                    ; descriptors in a list at most; a terminator follows
STAGE   = $4000                 ; the list as staged in C64 RAM
LISTA   = $1C900                ; the two list buffers in VRAM (low bytes 0)
LISTB   = $1E000
BITMAP  = $00000                ; layer 0: 320 x 200, 8 bits
MAPB    = $10000                ; layer 1: a 32 x 32 map of tile 0, all transparent
TILEB   = $11000
XSRC    = $010000               ; XRAM: block s at XSRC + s * $400, CW * CH bytes of s
XSIG    = $000100               ; XRAM: 8 bytes the REU fetches
CW      = 24
CH      = 28
COLS    = 13                    ; cells in a row of the bitmap
REUN    = 4                     ; REU fetches during a list

; cell I of the bitmap is at BITMAP + (I / COLS) * CH * 320 + (I .mod COLS) * CW;
; its last pixel is what a turn checks

ptr     = $FB                   ; 2 bytes: into the stage
sp      = $FD                   ; 2 bytes: into the screen

.bss
cnt:    .res 8 * 14             ; a phase: turns, D, O, U, R, F, speed (16 bits each)
rarea:  .res 24                 ; 8 guard bytes, the 8 the REU fetches, 8 guard bytes
rbuf    = rarea + 8
ginfo:  .res 2                  ; the first wrong byte around or in rbuf: its place in rarea + 1, and the byte
phase:  .res 1
cb:     .res 1                  ; the phase's offset into cnt
seq:    .res 1
n:      .res 1
smid:   .res 1                  ; the source address's middle and high byte this turn
shi:    .res 1
listmid: .res 1                 ; the list buffer's middle byte
left:   .res 2
tmp:    .res 1
savx:   .res 1
irqs:   .res 2                  ; interrupts handled
work:   .res 256                ; what the CPU works on while a list runs (phases 4-7)

.data
dsc:    .res 20                 ; descriptor 0 as it is written
        .byte VICX_DMA_NONE
        .res 11

.rodata
rexp:   .res 8, $EE             ; rarea as it has to be after a fetch
sig:    .byte $A5, $3C, $01, $FE, $5A, $C3, $80, $7F
        .res 8, $EE
cbtab:  .byte 0, 14, 28, 42, 56, 70, 84, 98
rowlo:  .repeat 8, I
        .byte <($0400 + 80 + 40 * I)
        .endrepeat
rowhi:  .repeat 8, I
        .byte >($0400 + 80 + 40 * I)
        .endrepeat
labels: .byte 4, 15, 21, 18, 6, 19                      ; D O U R F S
dstlo:  .repeat MAXN + 1, I
        .byte .lobyte(BITMAP + (I / COLS) * CH * 320 + (I .mod COLS) * CW)
        .endrepeat
dstmid: .repeat MAXN + 1, I
        .byte .hibyte(BITMAP + (I / COLS) * CH * 320 + (I .mod COLS) * CW)
        .endrepeat
dsthi:  .repeat MAXN + 1, I
        .byte .bankbyte(BITMAP + (I / COLS) * CH * 320 + (I .mod COLS) * CW)
        .endrepeat
chklo:  .repeat MAXN, I
        .byte .lobyte(BITMAP + (I / COLS) * CH * 320 + (I .mod COLS) * CW + (CH - 1) * 320 + CW - 1)
        .endrepeat
chkmid: .repeat MAXN, I
        .byte .hibyte(BITMAP + (I / COLS) * CH * 320 + (I .mod COLS) * CW + (CH - 1) * 320 + CW - 1)
        .endrepeat
chkhi:  .repeat MAXN, I
        .byte .bankbyte(BITMAP + (I / COLS) * CH * 320 + (I .mod COLS) * CW + (CH - 1) * 320 + CW - 1)
        .endrepeat

; descriptor 0's fields that change between its uses
.macro SETDSC op, flags, src, dst, len, fill
        lda #(op)
        sta dsc + VICX_D_OP
        lda #(flags)
        sta dsc + VICX_D_FLAGS
        lda #.lobyte(src)
        sta dsc + VICX_D_SRC
        lda #.hibyte(src)
        sta dsc + VICX_D_SRC + 1
        lda #.bankbyte(src)
        sta dsc + VICX_D_SRC + 2
        lda #.lobyte(dst)
        sta dsc + VICX_D_DST
        lda #.hibyte(dst)
        sta dsc + VICX_D_DST + 1
        lda #.bankbyte(dst)
        sta dsc + VICX_D_DST + 2
        lda #<(len)
        sta dsc + VICX_D_LEN
        lda #>(len)
        sta dsc + VICX_D_LEN + 1
        lda #(fill)
        sta dsc + VICX_D_FILL
.endmacro

.code
main:
        VICX_UNLOCK_SEQ
        lda VICX_CAP_BLIT
        and #VICX_BLIT_LIST
        bne :+
        FAIL 2
:       lda VICX_CAP_XRAM
        bne :+
        FAIL 3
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
        ldx #8 * 14 - 1
        lda #0
:       sta cnt,x
        dex
        bpl :-
        sta irqs
        sta irqs + 1
        sta ginfo
        sta ginfo + 1

        ; VRAM: the bitmap and the tile layer's map and tile 0 clear, the
        ; list buffers (to the top of VRAM) $FF
        SETDSC VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, BITMAP, 64000, 0
        jsr rundsc
        SETDSC VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, MAPB, $2000, 0
        jsr rundsc
        SETDSC VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, LISTA, $20000 - LISTA, $FF
        jsr rundsc

        ; XRAM: block s is CW * CH bytes of s
        SETDSC VICX_DMA_FILL, VICX_DMA_DST_XRAM, 0, XSRC, CW * CH, 0
        ldx #0
@xb:    stx dsc + VICX_D_FILL
        txa
        asl
        asl
        sta dsc + VICX_D_DST + 1
        txa
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        clc
        adc #.bankbyte(XSRC)
        sta dsc + VICX_D_DST + 2
        stx savx
        jsr rundsc
        ldx savx
        inx
        bne @xb

        ; the REU's 8 bytes: stashed, fetched back
        lda #<sig
        sta $DF02
        lda #>sig
        sta $DF03
        jsr reuaddr
        lda #$90                ; C64 -> REU, now
        sta $DF01
        jsr reufetch
        beq :+
        FAIL 4
:
        ; colours 16-255 (black after a reset), so the cells show
        VICX_P0_SET VICX_PALETTE + 16 * 4, VICX_STEP_1
        ldx #16
@pal:   txa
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
        bne @pal

        LAYER_SET VICX_LAYER0, VICX_LMODE_BITMAP8, 0, BITMAP, 0, 0, 0, 320, 0
        LAYER_SET VICX_LAYER1, VICX_LMODE_TILE8, 0, MAPB, TILEB, 0, 0, 0, 0
        lda #VICX_CTRL_L0 | VICX_CTRL_L1 | VICX_CTRL_BGTRANS
        sta VICX_CTRL

        jsr initstage
        SETDSC VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM, STAGE, LISTA, 0, 0
        lda #>LISTA
        sta listmid
        lda #0
        sta seq
        sta phase
        lda #5
        sta n

phloop: ldx phase
        lda cbtab,x
        sta cb
        cpx #2
        bne :+
        WAIT_FRAMES 150         ; the hold at 1 MHz after a reset is over
        WAIT_FRAMES 150
:       lda phase               ; bit 1: turbo
        and #2
        beq phslow
        lda #1
        sta $D030
        lda #$8F
        sta $D031
        bne phgo
phslow: sta $D031
        sta $D030
phgo:   jsr speed
        lda phase               ; bit 2: interrupts
        and #4
        beq :+
        jsr irqon
:       lda #<ITERS
        sta left
        lda #>ITERS
        sta left + 1
phturn: jsr turn
        lda left
        bne :+
        dec left + 1
:       dec left
        lda left
        ora left + 1
        bne phturn
        jsr irqoff
        jsr report
        inc phase
        lda phase
        cmp #8
        beq :+
        jmp phloop
:

        lda #0
        sta $D031
        sta $D030

        ; the interrupts counted, under the phases' lines
        lda #<($0400 + 400)
        sta sp
        lda #>($0400 + 400)
        sta sp + 1
        ldy #0
        lda #9                  ; I
        jsr putc
        lda irqs + 1
        jsr hex2
        lda irqs
        jsr hex2
        lda #$20
        jsr putc
        lda #7                  ; G
        jsr putc
        lda ginfo
        jsr hex2
        lda ginfo + 1
        jsr hex2
        lda irqs
        ora irqs + 1
        bne :+
        lda #6
        jmp result
:
        ; the verdict: the first count that is not 0
        ldx #0
        stx phase
vphase:    lda cbtab,x
        sta cb
        ldy #0
vkind:    sty tmp
        tya
        asl
        clc
        adc cb
        tax
        lda cnt + 2,x
        ora cnt + 3,x
        bne vbad
        iny
        cpy #5
        bne vkind
        inc phase
        ldx phase
        cpx #8
        bne vphase
        PASS
vbad:   lda phase
        asl
        asl
        asl
        clc
        adc tmp
        adc #$10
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
        inc seq                 ; never 0: that is a cleared pixel
:       lda n
        clc
        adc #7
        cmp #MAXN + 1
        bcc :+
        sbc #MAXN
:       sta n

        ; the stage: entries 0 to n - 1 this turn's source, entry n the end
        lda seq
        asl
        asl
        sta smid
        lda seq
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        clc
        adc #.bankbyte(XSRC)
        sta shi
        lda #<STAGE
        sta ptr
        lda #>STAGE
        sta ptr + 1
        ldx #0
@e:     ldy #VICX_D_OP
        lda #VICX_DMA_COPY
        sta (ptr),y
        ldy #VICX_D_SRC + 1
        lda smid
        sta (ptr),y
        iny
        lda shi
        sta (ptr),y
        jsr next32
        inx
        cpx n
        bne @e
        ldy #VICX_D_OP
        lda #$FF
        sta (ptr),y

        ; every cell's last pixel cleared
        ldy #MAXN - 1
@c:     lda chklo,y
        sta VICX_P0_ADDRL
        lda chkmid,y
        sta VICX_P0_ADDRM
        lda chkhi,y
        sta VICX_P0_ADDRH
        lda #0
        sta VICX_P0_DATA
        dey
        bpl @c

        ; the upload: (n + 1) * 32 bytes
        lda listmid
        sta dsc + VICX_D_DST + 1
        ldx n
        inx
        txa
        asl
        asl
        asl
        asl
        asl
        sta dsc + VICX_D_LEN
        txa
        lsr
        lsr
        lsr
        sta dsc + VICX_D_LEN + 1
        jsr rundsc

        ; the list, at once
        VICX_P0_SET VICX_DMALIST, VICX_STEP_1
        lda #0
        sta VICX_P0_DATA
        lda listmid
        sta VICX_P0_DATA
        lda #.bankbyte(LISTA)
        sta VICX_P0_DATA
        lda #VICX_DMA_LIST
        sta VICX_DMA_CMD

        lda phase
        lsr
        bcc @wait
        ldx #REUN
@r:     stx savx
        jsr reufetch
        beq :+
        lda #8
        jsr bump
:       ldx savx
        dex
        bne @r
@wait:  lda phase               ; with interrupts: work in RAM first
        and #4
        beq @poll
        ldy #2
@w2:    ldx #0
@w1:    inc work,x
        inx
        bne @w1
        dey
        bne @w2
@poll:  DMA_WAIT

        ; the cells
        ldy #0
@k:     jsr cellrd
        cpy n
        bcs @tail
        cmp seq
        beq @ok
        jsr cellrd              ; wrong: once more, after a while
        jsr settle
        lda VICX_P0_DATA
        cmp seq
        beq @early
        lda #2                  ; D
        jsr bump
        jmp @ok
@tail:  cmp #0
        beq @ok
        jsr cellrd
        jsr settle
        lda VICX_P0_DATA
        cmp #0
        beq @early
        lda #4                  ; O
        jsr bump
        jmp @ok
@early: lda #10                 ; F
        jsr bump
@ok:    iny
        cpy #MAXN
        bne @k

        ; the list as VRAM holds it: +3 of each entry, the port stepping by
        ; 32; a wrong byte is read again with the address set
        lda #0
        ldx #.bankbyte(LISTA) | VICX_STEP_32
        jsr setent
        ldy #0
@u:     lda VICX_P0_DATA
        cmp smid
        beq @un
        tya
        ldx #.bankbyte(LISTA)
        jsr setent
        jsr settle
        lda VICX_P0_DATA
        jsr again
        tya                     ; the port back on the next entry
        clc
        adc #1
        ldx #.bankbyte(LISTA) | VICX_STEP_32
        jsr setent
@un:    iny
        cpy n
        bne @u
        ; the terminator, its address set; if wrong, once more
        lda #$FF
        sta smid
        jsr setterm
        lda VICX_P0_DATA
        cmp #$FF
        beq :+
        jsr setterm
        jsr settle
        lda VICX_P0_DATA
        jsr again
:
        lda #0                  ; a turn
        jsr bump
        lda listmid             ; the other buffer next
        eor #(>LISTA) ^ (>LISTB)
        sta listmid
        rts

; --- helpers -----------------------------------------------------------

; count: A = the counter's offset in its phase (0, 2, ...).  Uses A, X.
bump:   clc
        adc cb
        tax
        inc cnt,x
        bne :+
        inc cnt + 1,x
        bne :+
        lda #$FF                ; it stays at $FFFF
        sta cnt,x
        sta cnt + 1,x
:       rts

; port 0 at cell Y's last pixel, and the byte there in A
cellrd: lda chklo,y
        sta VICX_P0_ADDRL
        lda chkmid,y
        sta VICX_P0_ADDRM
        lda chkhi,y
        sta VICX_P0_ADDRH
        lda VICX_P0_DATA
        rts

; sixteen bus cycles, for the port's block to come before a second read
; (it waits behind up to sixteen queued writes).  Uses X.
settle: ldx #16
:       bit VICX_DMA_CMD
        dex
        bne :-
        rts

; a second read's byte in A, against smid: U when wrong again, else F
again:  cmp smid
        beq :+
        lda #6                  ; U
        jmp bump
:       lda #10                 ; F
        jmp bump

; port 0 at +3 of the list's entry A, the address's high byte and step X
setent: sta tmp
        asl
        asl
        asl
        asl
        asl
        ora #VICX_D_SRC + 1
        sta VICX_P0_ADDRL
        lda tmp
        lsr
        lsr
        lsr
        clc
        adc listmid
        sta VICX_P0_ADDRM
        stx VICX_P0_ADDRH
        rts

; port 0 at the terminator (entry n, +0), no step
setterm:
        lda n
        asl
        asl
        asl
        asl
        asl
        sta VICX_P0_ADDRL
        lda n
        lsr
        lsr
        lsr
        clc
        adc listmid
        sta VICX_P0_ADDRM
        lda #.bankbyte(LISTA)
        sta VICX_P0_ADDRH
        rts

; interrupts on: VIC-X's frame interrupt and CIA 1's timer A, through the
; KERNAL's vector
irqon:  sei
        lda #<irq
        sta $0314
        lda #>irq
        sta $0315
        lda #$7F
        sta $DC0D               ; CIA 1: none but timer A
        lda $DC0D
        lda #<2999
        sta $DC04
        lda #>2999
        sta $DC05
        lda #$11
        sta $DC0E               ; started, continuous
        lda #$81
        sta $DC0D
        lda #$07
        sta VICX_IRQ_STAT
        lda #VICX_IRQ_FRAME
        sta VICX_IRQ_EN
        cli
        rts

irqoff: sei
        lda #$7F
        sta $DC0D
        lda $DC0D
        lda #0
        sta VICX_IRQ_EN
        rts

; the handler (the KERNAL has saved A, X and Y): as a music player's
irq:    lda $DC0D               ; CIA 1's interrupt acknowledged
        lda VICX_IRQ_STAT
        and #VICX_IRQ_FRAME
        beq :+
        sta VICX_IRQ_STAT       ; the frame interrupt acknowledged
:       ldx #24
        lda #0
:       sta $D400,x
        sta $D420,x
        dex
        bpl :-
        inc irqs
        bne :+
        inc irqs + 1
:       jmp $EA81               ; registers back, RTI

next32: lda ptr
        clc
        adc #32
        sta ptr
        bcc :+
        inc ptr + 1
:       rts

; descriptor 0 written whole, started, waited for.  Uses A, X.
rundsc: VICX_P0_SET VICX_DMADESC, VICX_STEP_1
        ldx #0
:       lda dsc,x
        sta VICX_P0_DATA
        inx
        cpx #32
        bne :-
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        rts

; the stage: MAXN + 1 entries with everything a turn does not change
initstage:
        lda #<STAGE
        sta ptr
        lda #>STAGE
        sta ptr + 1
        ldx #0
@s:     ldy #31
        lda #0
:       sta (ptr),y
        dey
        bpl :-
        ldy #VICX_D_FLAGS
        lda #VICX_DMA_SRC_XRAM | VICX_DMA_DST_VRAM | VICX_DMA_2D
        sta (ptr),y
        ldy #VICX_D_DST
        lda dstlo,x
        sta (ptr),y
        iny
        lda dstmid,x
        sta (ptr),y
        iny
        lda dsthi,x
        sta (ptr),y
        ldy #VICX_D_LEN
        lda #CW
        sta (ptr),y
        ldy #VICX_D_HEIGHT
        lda #CH
        sta (ptr),y
        ldy #VICX_D_SSTRIDE
        lda #CW
        sta (ptr),y
        ldy #VICX_D_DSTRIDE
        lda #<320
        sta (ptr),y
        iny
        lda #>320
        sta (ptr),y
        ldy #VICX_D_NEXT
        lda #VICX_DMA_NONE
        sta (ptr),y
        jsr next32
        inx
        cpx #MAXN + 1
        bne @s
        rts

; the REU's address, length and address control for the 8 bytes at XSIG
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

; fetch them into rbuf and compare, the 8 bytes before and after it too
; (set to $EE first): Z set when all 24 are right.  The first wrong byte's
; place and value are kept in ginfo.
reufetch:
        ldy #23
        lda #$EE
:       sta rarea,y
        dey
        bpl :-
        lda #<rbuf
        sta $DF02
        lda #>rbuf
        sta $DF03
        jsr reuaddr
        lda #$91                ; REU -> C64, now
        sta $DF01
        ldy #23
:       lda rarea,y
        cmp rexp,y
        bne @bad
        dey
        bpl :-
        lda #0
        rts
@bad:   ldx ginfo
        bne :+
        sta ginfo + 1
        iny
        sty ginfo
:       lda #1
        rts

; how often a loop around a read of FRAME runs in one frame, into the
; phase's sixth counter
speed:  ldx #0
        ldy #0
        lda VICX_FRAME
:       cmp VICX_FRAME
        beq :-
        lda VICX_FRAME
@l:     inx
        bne :+
        iny
:       cmp VICX_FRAME
        beq @l
        stx tmp
        ldx cb
        lda tmp
        sta cnt + 12,x
        tya
        sta cnt + 13,x
        rts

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
@f:     lda labels,x
        jsr putc
        stx savx
        txa
        asl
        clc
        adc cb
        tax
        lda cnt + 3,x
        jsr hex2
        lda cnt + 2,x
        jsr hex2
        ldx savx
        lda #$20
        jsr putc
        inx
        cpx #6
        bne @f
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
