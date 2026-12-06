; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; VX80 - an 80-column screen editor on VIC-X's text layer
; (notes/basic-extension.md section 13, vx80/README.md).
;
; The KERNAL's screen device, in 80 columns: CHROUT for device 3 and CHRIN
; for the keyboard (device 0) go through VX80 while it is on; everything
; else, and the keyboard scan, stays the KERNAL's.  The text is in VRAM:
; screen codes at MAT, attributes (colour) right behind them at ATR, the
; character ROM's two sets at FNT.  Layer 0 shows it as a hires text layer;
; CTRL bit 5 (X8) hides the VIC-II's own screen.  Scrolling and clearing
; are DMA copies and fills; the cursor and its blink are the layer's.
;
; A line is one row of 80 (no linked lines).  The KERNAL's variables keep
; their meaning: $D3 column, $D6 row, $C7 reverse, $D4 quote mode, $D8
; inserts, 646 colour, so POS, TAB, PLOT and POKE 646 work.
;
; Uses port 1 and DMA descriptor 3, as VIC-X BASIC does; port 1 is put back
; as it was after each call.  Layer 0's setup and CTRL are saved when it
; goes to 80 columns and put back at 40.  Needs X1, X3, X4, X7 and X8.
;
; Entry points (SYS): 36864 80 columns, 36867 40 columns, 36870 install
; (hooks only).  C= and F1 swap 40 and 80.

.include "vicx.inc"

; KERNAL and BASIC
CHRINV  = $0324
CHROUTV = $0326
KEYLOGV = $028F
IMAINV  = $0302
DFLTN   = $99
DFLTO   = $9A
LSTX    = $C5
NDX     = $C6
RVS     = $C7
SFDX    = $CB
BLNSW   = $CC
CRSW    = $D0
PNTR    = $D3
QTSW    = $D4
TBLX    = $D6
INSRT   = $D8
KEYD    = $0277
COLOR   = $0286
SHFLAG  = $028D
MODE    = $0291
GETIN   = $FFE4
CLRSCR  = $E544                 ; the KERNAL's clear screen (40 columns)
KCHROUT = $FFD2

; VRAM: bank 1 ($1xxxx), so only the low 16 bits move
VBANK   = $01
MAT     = $E000                 ; 2000 screen codes
ATR     = MAT + 2000            ; 2000 attributes (the colour)
FNT     = $F000                 ; 4 KB: the ROM's two sets

P1L     = VICX_P1_ADDRL
P1M     = VICX_P1_ADDRM
P1H     = VICX_P1_ADDRH
P1D     = VICX_P1_DATA
NEED2   = VICX_FEAT2_HIRES | VICX_FEAT2_TEXT | VICX_FEAT2_OPAQUE0 | VICX_FEAT2_PORTOFS | VICX_FEAT2_NOBADL

L0      = VICX_LAYER0 & $FFFF   ; $0800 in register space ($2xxxx)
DESC3   = (VICX_DMADESC + 96) & $FFFF

.segment "LOADADDR"
        .word $0801

.segment "EXEHDR"
        .word @next
        .word 10                ; 10 SYS 2061
        .byte $9E, "2061", 0
@next:  .word 0

.import __VX_LOAD__, __VX_RUN__, __VX_SIZE__

; =======================================================================
; VX80.PRG: copy VX80 to $9000, install it, go to 80 columns, NEW

.segment "STUB"
        lda #<__VX_LOAD__
        sta $FB
        lda #>__VX_LOAD__
        sta $FC
        lda #<__VX_RUN__
        sta $FD
        lda #>__VX_RUN__
        sta $FE
        ldy #0                  ; exactly its size: VIC-X BASIC may be at $9800
        ldx #>__VX_SIZE__
        beq @rest
@page:  lda ($FB),y
        sta ($FD),y
        iny
        bne @page
        inc $FC
        inc $FE
        dex
        bne @page
@rest:  cpy #<__VX_SIZE__
        beq @inst
        lda ($FB),y
        sta ($FD),y
        iny
        bne @rest
@inst:  jsr install
        jsr on80
        ldx #0
        bcc @ban
        ldx #nov2 - banner      ; 40 columns: say why
@ban:   lda banner,x
        beq @new
        jsr KCHROUT
        inx
        bne @ban
@new:   jsr $A644               ; NEW, with BASIC's new top (it resets the
        jmp $E386               ; stack, so on to READY, not back to SYS)

banner: .byte "VX80 1.0", 13, 0       ; (upper case: PETSCII letters)
nov2:   .byte "VX80 1.0: NEEDS VIC-X V2", 13, 0

; =======================================================================
; VX80 itself, at $9000

.segment "VX"

        jmp on80                ; 36864
        jmp off40               ; 36867
        jmp install             ; 36870
        .byte $56, $58, $38, $30        ; "VX80": VIC-X BASIC's VTEXT looks for it

; --- install: the hooks, and BASIC's top of memory down to $9000 --------
install:
        lda CHROUTV+1
        cmp #>vchrout
        beq @hooked
        lda CHRINV
        sta oldin
        lda CHRINV+1
        sta oldin+1
        lda CHROUTV
        sta oldout
        lda CHROUTV+1
        sta oldout+1
@hooked:
        lda IMAINV+1
        cmp #>imain
        beq @main
        lda IMAINV
        sta oldmain
        lda IMAINV+1
        sta oldmain+1
@main:
        jsr hook
        lda #<imain
        sta IMAINV
        lda #>imain
        sta IMAINV+1
        lda $38                 ; BASIC's top above $9000: down to $9000
        cmp #>__VX_RUN__
        bcc @top
        lda #0
        sta $37
        sta $33
        sta $0283
        lda #>__VX_RUN__
        sta $38
        sta $34
        sta $0284
@top:   rts

; the I/O hooks and the C= F1 key (the KERNAL's RESTORE puts the first
; two back, its screen set-up the third)
hook:   lda #<vchrin
        sta CHRINV
        lda #>vchrin
        sta CHRINV+1
        lda #<vchrout
        sta CHROUTV
        lda #>vchrout
        sta CHROUTV+1
        lda #<keylog
        sta KEYLOGV
        lda #>keylog
        sta KEYLOGV+1
        rts

; IMAIN, at every READY: after RUN/STOP-RESTORE the hooks are gone, and an
; 80-column screen would still hide the KERNAL's; back to 40, hooks again
imain:  lda CHROUTV+1
        cmp #>vchrout
        beq @ok
        lda mode
        beq @hk
        jsr down
@hk:    jsr hook
@ok:    jmp (oldmain)

; KEYLOG, in the keyboard scan: C= and F1 (a new press) asks for the swap.
; At 40 columns, with the KERNAL waiting for a line, CLR and RETURN end
; that wait, so the next CHRIN does the swap.
keylog: lda SHFLAG
        cmp #2
        bne @k
        lda SFDX
        cmp #4
        bne @k
        cmp LSTX
        beq @k
        sta want
        lda mode
        bne @k
        lda BLNSW
        bne @k
        ldx NDX
        cpx #9
        bcs @k
        lda #$93
        sta KEYD,x
        lda #13
        sta KEYD+1,x
        inx
        inx
        stx NDX
@k:     jmp $EB48

; =======================================================================
; 80 columns on: A = 0 and C clear, or C set if this VIC-X can't

on80:   lda mode
        beq @go
        lda #0
        clc
        rts
@go:    jsr isvx                ; VIC-X unlocked?
        beq @unl
        sei                     ; unlock
        lda #VICX_KEY1
        sta VICX_UNLOCK
        lda #VICX_KEY2
        sta VICX_UNLOCK
        lda #VICX_KEY3
        sta VICX_UNLOCK
        cli
        jsr isvx
        bne @no
        lda #1
        .byte $2C
@unl:   lda #0
        sta was
        lda VICX_CAP_FEAT
        bpl @nofe
        lda VICX_CAP_FEAT2
        and #NEED2
        cmp #NEED2
        beq @yes
@nofe:  lda was
        beq @no
        lda #VICX_RELOCK
        sta VICX_UNLOCK
@no:    sec
        rts
@yes:   jsr psave
        ; layer 0's setup and CTRL, kept for 40 columns
        jsr p1l0
        ldx #0
@sv:    lda P1D
        sta saved,x
        inx
        cpx #23
        bne @sv
        lda VICX_CTRL
        sta savctl
        ; the font: the character ROM, 4 KB, by the CPU (DMA can't read ROM)
        lda #<FNT
        sta P1L
        lda #>FNT
        sta P1M
        lda #VBANK | VICX_STEP_1
        sta P1H
        sei
        lda $01
        sta tmp                 ; I/O in
        and #$FB
        sta tmp+1               ; the character ROM in, I/O out
        lda #$D0
        sta @rd+2
        ldx #16
        ldy #0
@rd2:   lda tmp+1
        sta $01
@rd:    lda $D000,y
        pha
        lda tmp
        sta $01
        pla
        sta P1D
        iny
        bne @rd2
        inc @rd+2
        dex
        bne @rd2
        cli
        ; the layer
        jsr p1l0
        ldx #0
@ly:    lda setup,x
        sta P1D
        inx
        cpx #23
        bne @ly
        lda #1
        sta mode
        jsr cls
        lda #$FF
        sta curcase
        sta curbg
        jsr setcase
        lda VICX_CTRL           ; the VIC-II's screen hidden, its background
        ora #VICX_CTRL_L0 | VICX_CTRL_NOBADL | VICX_CTRL_BGTRANS
        sta VICX_CTRL           ; see-through: the layer's cells show
        jsr prest
        lda #0
        clc
        rts

; Z set when VIC-X answers (unlocked)
isvx:   lda VICX_ID0
        cmp #$56
        bne @r
        lda VICX_ID1
        cmp #$58
@r:     rts

; =======================================================================
; 40 columns: layer 0 and CTRL as they were, the KERNAL's screen cleared

off40:  lda mode
        beq @r
        jsr down
        jsr CLRSCR
@r:     rts

down:   lda #0
        sta mode
        sta want
        jsr isvx
        bne @gone
        jsr psave
        jsr p1l0
        ldx #0
@rs:    lda saved,x
        sta P1D
        inx
        cpx #23
        bne @rs
        lda savctl
        sta VICX_CTRL
        jsr prest
@gone:  rts                     ; (VIC-X stays unlocked: a program may use it)

; =======================================================================
; CHROUT

vchrout:
        sta ch
        txa
        pha
        tya
        pha
        lda DFLTO
        cmp #3
        bne @k
        jsr swapq
        lda mode
        beq @k
        jsr isvx
        bne @lost
        jsr psave
        lda ch
        jsr print
        jsr prest
        pla
        tay
        pla
        tax
        lda ch
        clc
        rts
@lost:  jsr down                ; VIC-X relocked behind VX80's back
@k:     pla
        tay
        pla
        tax
        lda ch
        jmp (oldout)

; a swap asked for by C= F1, between lines
swapq:  lda want
        beq @r
        lda CRSW
        bne @r
        lda #0
        sta want
        lda mode
        beq @on
        jmp off40
@on:    jsr on80
        bcc @r
        lda #0                  ; not possible: forget it
        sta want
@r:     rts

; =======================================================================
; CHRIN

vchrin: txa
        pha
        tya
        pha
        lda DFLTN
        bne @k
        jsr swapq
        lda mode
        beq @k
        jsr isvx
        beq @v
        jsr down
@k:     pla
        tay
        pla
        tax
        jmp (oldin)
@v:     jsr psave
        lda CRSW
        bne @give
        ; a new line: wait for keys, show them, until RETURN
        lda TBLX
        sta lrow
        lda PNTR
        sta lcol
        lda #0
        sta QTSW
        sta INSRT
@key:   jsr curon
@wt:    lda want
        bne @sw
        jsr setcase
        jsr GETIN
        beq @wt
        cmp #13
        beq @ret
        cmp #$8D
        beq @ret
        jsr print
        jmp @key
@sw:    jsr curoff              ; C= F1: 40 columns, the KERNAL's input
        jsr prest
        jsr swapq
        pla
        tay
        pla
        tax
        jmp (oldin)
@ret:   jsr curoff
        jsr getline
        lda #13
        jsr print               ; to the next line
        lda #1
        sta CRSW
        lda #0
        sta lidx
@give:  ldx lidx
        cpx llen
        bcs @end
        lda lbuf,x
        inc lidx
        bne @out
@end:   lda #0
        sta CRSW
        lda #13
@out:   sta ch
        jsr prest
        pla
        tay
        pla
        tax
        lda ch
        clc
        rts

; the line under the cursor into lbuf as PETSCII: from where the input
; began if still on that row, else from column 0; trailing spaces dropped
getline:
        ldx #0
        lda TBLX
        cmp lrow
        bne @c0
        ldx lcol
@c0:    stx tmp
        lda TBLX
        jsr cell                ; port 1 to that column's screen code
        lda #80
        sec
        sbc tmp
        sta tmp                 ; cells to read
        lda #0
        sta llen
        sta QTSW
        tay
@lp:    lda P1D
        sta tmp+1
        ; screen code to PETSCII, as the KERNAL's line input does
        and #$3F
        asl tmp+1
        bit tmp+1
        bpl @n6
        ora #$80
@n6:    bcc @nr
        ldx QTSW                ; reversed: a control code in quotes
        bne @nq
@nr:    bvs @nq
        ora #$40
@nq:    cmp #$22
        bne @st
        pha
        lda QTSW
        eor #1
        sta QTSW
        pla
@st:    sta lbuf,y
        iny
        cmp #' '
        beq @sp
        sty llen                ; length up to the last non-space
@sp:    dec tmp
        bne @lp
        lda #0
        sta QTSW
        rts

; =======================================================================
; print: A (PETSCII) on the 80-column screen, as the KERNAL's editor does

print:  sta ch
        cmp #13
        beq @cr
        cmp #$8D
        beq @cr
        tax
        and #$7F
        cmp #$20
        bcs @prt                ; printable
        ; a control code: printed reversed in quotes or after INST,
        ; except DEL in quote mode
        cpx #$14
        bne @q
        ldy INSRT
        bne @rv
        jmp del
@q:     ldy QTSW
        bne @rv
        ldy INSRT
        bne @rv
        jmp ctrl
@rv:    txa
        bmi @rvs
        ora #$80                ; $00-$1F: screen codes $80-$9F
        bne @put
@rvs:   and #$7F
        ora #$C0                ; $80-$9F: screen codes $C0-$DF
        bne @put
@cr:    lda #0
        sta QTSW
        sta RVS
        sta INSRT
        sta PNTR
        jmp down1
@prt:   txa
        bmi @sh
        cmp #$60
        bcc @lo
        and #$DF                ; $60-$7F as $C0-$DF
        bne @qt
@lo:    and #$3F
        bne @qt
@sh:    and #$7F                ; $A0-$FF
        cmp #$7F
        bne @s1
        lda #$5E                ; pi
        bne @qt
@s1:    ora #$40
@qt:    ldy ch
        cpy #$22
        bne @put
        pha
        lda QTSW
        eor #1
        sta QTSW
        pla
@put:   ldy RVS
        beq @nrv
        ora #$80
@nrv:   pha
        lda TBLX
        ldx PNTR
        jsr cell
        pla
        sta P1D
        lda TBLX
        jsr acell
        lda COLOR
        and #$0F
        sta P1D
        lda INSRT
        beq @adv
        dec INSRT
@adv:   inc PNTR                ; next column, then the next line
        lda PNTR
        cmp #80
        bcc @r
        lda #0
        sta PNTR
        jmp down1
@r:     rts

; control codes outside quotes
ctrl:   txa
        ldx #ncol-1             ; colour codes
@c:     cmp colcode,x
        beq @col
        dex
        bpl @c
        ldx #nctl-1             ; editing codes
@e:     cmp ctlcode,x
        beq @go
        dex
        bpl @e
        cmp #$12
        beq @rvon
        cmp #$92
        beq @rvoff
        cmp #$0E
        beq @lower
        cmp #$8E
        beq @upper
        cmp #$08
        beq @lock
        cmp #$09
        beq @unlk
        rts
@col:   stx COLOR
        rts
@rvon:  lda #1
        .byte $2C
@rvoff: lda #0
        sta RVS
        rts
@lower: lda $D018
        ora #$02
        bne @case
@upper: lda $D018
        and #$FD
@case:  sta $D018
        jmp setcase
@lock:  lda #$80
        .byte $2C
@unlk:  lda #0
        sta MODE
        rts
@go:    lda ctlhi,x
        pha
        lda ctllo,x
        pha
        rts

home:   lda #0
        sta PNTR
        sta TBLX
        rts

up1:    lda TBLX
        beq @r
        dec TBLX
@r:     rts

down1:  lda TBLX
        cmp #24
        bcs scroll
        inc TBLX
        rts

right:  inc PNTR
        lda PNTR
        cmp #80
        bcc @r
        lda #0
        sta PNTR
        jmp down1
@r:     rts

left:   lda PNTR
        beq @wrap
        dec PNTR
        rts
@wrap:  lda TBLX
        beq @r
        dec TBLX
        lda #79
        sta PNTR
@r:     rts

; clear the screen (spaces in the current colour), cursor home
cls:    lda #<MAT
        ldx #>MAT
        ldy #<2000
        jsr fill20
        lda #<ATR
        ldx #>ATR
        ldy #<2000
        jsr fillc
        jmp home

; up one line: rows 1-24 (and the attributes behind them) up by 80, then
; the last row cleared
scroll: lda #<(MAT + 80)
        sta d_src
        lda #>(MAT + 80)
        sta d_src+1
        lda #<MAT
        sta d_dst
        lda #>MAT
        sta d_dst+1
        lda #<3920
        sta d_len
        lda #>3920
        sta d_len+1
        lda #VICX_DMA_COPY
        jsr dma
        lda #<(MAT + 1920)
        ldx #>(MAT + 1920)
        ldy #80
        jsr fill20
        lda #<(ATR + 1920)
        ldx #>(ATR + 1920)
        ldy #80
        ; fall through: the last row's attributes

; fill Y (or 2000 when Y is 208, its low byte) bytes at X:A with the colour
fillc:  sta d_dst
        lda COLOR
        and #$0F
        bpl fillv
; ... or with spaces
fill20: sta d_dst
        lda #$20
fillv:  sta d_fill
        stx d_dst+1
        sty d_len
        lda #0
        cpy #<2000
        bne @s
        lda #>2000
@s:     sta d_len+1
        lda #VICX_DMA_FILL

; run descriptor 3 (op in A) and wait for it
dma:    pha
@w:     bit VICX_DMA_CMD
        bmi @w
        lda #<DESC3
        sta P1L
        lda #>DESC3
        sta P1M
        lda #2 | VICX_STEP_1
        sta P1H
        pla
        sta P1D                 ; +0 op
        lda #VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM
        sta P1D                 ; +1
        lda d_src
        sta P1D                 ; +2-+5 source
        lda d_src+1
        sta P1D
        lda #VBANK
        sta P1D
        lda #0
        sta P1D
        lda d_dst
        sta P1D                 ; +6-+9 destination
        lda d_dst+1
        sta P1D
        lda #VBANK
        sta P1D
        lda #0
        sta P1D
        lda d_len
        sta P1D                 ; +10-+11
        lda d_len+1
        sta P1D
        ldx #6
        lda #0
@z:     sta P1D                 ; +12-+17
        dex
        bne @z
        lda d_fill
        sta P1D                 ; +18
        lda #0
        sta P1D                 ; +19
        lda #VICX_DMA_NONE
        sta P1D                 ; +20
        lda #3
        sta VICX_DMA_CMD
@d:     bit VICX_DMA_CMD
        bmi @d
        rts

; DEL: the rest of the row left by one, a space at its end (at column 0,
; the last cell of the row above cleared)
del:    lda PNTR
        bne @in
        lda TBLX
        beq @r
        dec TBLX
        lda #79
        sta PNTR
        bne @end
@in:    dec PNTR
        lda #1
        sta VICX_P1_OFS
        lda TBLX
        ldx PNTR
        jsr cell
        jsr @sh
        lda TBLX
        ldx PNTR
        jsr acell
        jsr @sh
@end:   lda TBLX
        ldx #79
        jsr cell
        lda #$20
        sta P1D
@r:     rts
@sh:    lda #79                 ; columns PNTR..78 take PNTR+1..79
        sec
        sbc PNTR
        tax
        beq @e
@l:     lda VICX_P1_ODATA
        sta P1D
        dex
        bne @l
@e:     rts

; INST: the rest of the row right by one, unless its last cell is in use;
; a space at the cursor
ins:    lda TBLX
        ldx #79
        jsr cell
        lda P1D
        cmp #$20
        bne @r
        lda #2
        sta VICX_P1_OFS
        lda TBLX
        ldx #78
        jsr cell
        lda #VBANK | VICX_STEP_1 | VICX_STEP_BACK
        sta P1H
        jsr @sh
        lda TBLX
        ldx #78
        jsr acell
        lda #VBANK | VICX_STEP_1 | VICX_STEP_BACK
        sta P1H
        jsr @sh
        lda TBLX
        ldx PNTR
        jsr cell
        lda #$20
        sta P1D
        inc INSRT
@r:     rts
@sh:    lda #79                 ; columns 78 down to PNTR move right
        sec
        sbc PNTR
        tax
        beq @e
@l:     lda P1D
        sta VICX_P1_ODATA
        dex
        bne @l
@e:     rts

; =======================================================================
; helpers

; port 1 to the screen code (cell) or the attribute (acell) at row A,
; column X, step 1 (forwards); X is kept
cell:   asl
        tay
        txa
        clc
        adc rows,y
        sta P1L
        lda rows+1,y
        adc #0
        sta P1M
        lda #VBANK | VICX_STEP_1
        sta P1H
        rts
acell:  jsr cell
        lda P1L
        clc
        adc #<2000
        tay
        lda P1M
        adc #>2000
        sty P1L
        sta P1M
        lda #VBANK | VICX_STEP_1
        sta P1H                 ; the high byte last
        rts

; port 1 to layer 0's setup, step 1
p1l0:   lda #<L0
        sta P1L
        lda #>L0
        sta P1M
        lda #2 | VICX_STEP_1
        sta P1H
        rts

; port 1 and its offset: saved, put back
psave:  lda P1L
        sta pkeep
        lda P1M
        sta pkeep+1
        lda P1H
        sta pkeep+2
        lda VICX_P1_OFS
        sta pkeep+3
        rts
prest:  lda pkeep+3
        sta VICX_P1_OFS
        lda pkeep
        sta P1L
        lda pkeep+1
        sta P1M
        lda pkeep+2
        sta P1H
        rts

; the cursor: shown at the cursor's cell, or hidden (row 255)
curon:  lda PNTR
        ldx TBLX
        .byte $2C
curoff: ldx #255
        pha
        lda #<(L0 + VICX_L_CURSX)
        sta P1L
        lda #>(L0 + VICX_L_CURSX)
        sta P1M
        lda #2 | VICX_STEP_1
        sta P1H
        pla
        sta P1D
        stx P1D
        rts

; the case: the layer's sets swapped while the VIC-II has lower case
; ($D018 bit 1, which C= SHIFT flips in the keyboard scan); and the cells'
; background, $D021's colour
setcase:
        lda $D021
        and #$0F
        cmp curbg
        beq @c
        sta curbg
        lda #<(L0 + VICX_L_TEXTBG)
        sta P1L
        lda #>(L0 + VICX_L_TEXTBG)
        sta P1M
        lda #2 | VICX_STEP_1
        sta P1H
        lda curbg
        sta P1D
@c:     lda $D018
        and #$02
        cmp curcase
        beq @r
        sta curcase
        lsr
        ora #VICX_LMODE_HIRES | VICX_LMODE_TEXT | VICX_LMODE_OPAQUE0
        pha
        jsr p1l0
        pla
        sta P1D
@r:     rts

; =======================================================================
; data

; layer 0: hires text, 80 x 25 from MAT, the font at FNT, stride 80, the
; cells' background drawn (colour 0 too: X4; setcase gives it $D021's
; colour), attributes at ATR,
; no cursor, a block cursor that blinks every 20 frames
setup:  .byte VICX_LMODE_HIRES | VICX_LMODE_TEXT | VICX_LMODE_OPAQUE0, 0
        .byte <MAT, >MAT, VBANK
        .byte <FNT, >FNT, VBANK
        .byte 0, 0, 0, 0
        .byte 80, 0
        .byte 0, 0
        .byte <ATR, >ATR, VBANK
        .byte 0, 255
        .byte $38 | $40, 20

; PETSCII colour codes, for colours 0-15
colcode: .byte $90, $05, $1C, $9F, $9C, $1E, $1F, $9E
         .byte $81, $95, $96, $97, $98, $99, $9A, $9B
ncol = * - colcode

; editing codes: clear, home, down, up, right, left, insert
ctlcode: .byte $93, $13, $11, $91, $1D, $9D, $94
nctl = * - ctlcode
ctllo:  .lobytes cls - 1, home - 1, down1 - 1, up1 - 1, right - 1, left - 1, ins - 1
ctlhi:  .hibytes cls - 1, home - 1, down1 - 1, up1 - 1, right - 1, left - 1, ins - 1

; the first screen code of each row
rows:
.repeat 25, r
        .word MAT + r * 80
.endrepeat

; state
mode:   .byte 0                 ; 1: 80 columns
want:   .byte 0                 ; C= F1 seen
was:    .byte 0                 ; 1: VX80 unlocked VIC-X (to look at it)
curcase: .byte $FF
curbg:  .byte $FF
oldin:  .word 0
oldout: .word 0
oldmain: .word 0

.segment "VXBSS"
ch:     .res 1
tmp:    .res 2
lrow:   .res 1
lcol:   .res 1
llen:   .res 1
lidx:   .res 1
pkeep:  .res 4
savctl: .res 1
saved:  .res 23
d_src:  .res 2
d_dst:  .res 2
d_len:  .res 2
d_fill: .res 1
lbuf:   .res 80
