; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; vxbasic.s - VIC-X BASIC: a BASIC V2 wedge for VIC-X
;
; Design, with the commands and their syntax: notes/basic-extension.md
; sections 1-10.  Build, memory map and notes: basic/README.md.
;
; VXBASIC.PRG is a BASIC "SYS 2061" installer at $0801.  It copies the
; wedge's two parts into place, the front end (segment WEDGE) to $C000-$CEFF
; and the back end (WEDGELO) to $9800-$9FFF, points the BASIC vectors
; $0300-$030B at it, lowers BASIC's top of memory to $9800, prints a banner
; and does NEW.  The front end starts with its own 12-byte vector block, so
; a host can do the same with VXBASIC.BIN, the image of $9800-$CEFF: write
; it, then copy the 12 bytes at $C000 to $0300 (README.md).
;
; Hooks: IERROR (errors 30-32), ICRNCH (tokeniser), IQPLOP (LIST), IGONE
; (statements $CC-$E4 and $EA), IEVAL (functions $E5-$E9 and $hex
; constants).
; Uses port 1 and DMA descriptor 3 only; $CF00-$CFFF is its buffer and
; $FB-$FE its zero page.

.include "vicx.inc"
.macpack longbranch

; --- BASIC and KERNAL ---------------------------------------------------
CHRGET  = $0073
CHRGOT  = $0079
TXTPTR  = $7A
VALTYP  = $0D
ENDCHR  = $08
COUNT   = $0B
DORES   = $0F                   ; cruncher: DATA flag; LIST: quote flag
LSTPOS  = $49
CRSAVE  = $71
INDEX   = $22
FACEXP  = $61
FACHO   = $62                   ; $62-$65, most significant first
FACSGN  = $66
FACOV   = $70
STATUS  = $90
BUF     = $0200

ERROR   = $A437
ERRMSG  = $A447                 ; prints the message at (INDEX)
NEWSTT  = $A7AE
GONE3   = $A7E7                 ; JSR GONE3-execute, JMP NEWSTT
QPLOP   = $A71A
QPLOPCH = $A6EF                 ; LIST: print A (last character of a keyword)
EVALX   = $AE8D                 ; EVAL after its CHRGET (C and Z from CHRGOT)
ROMKW   = $A09E
FRMNUM  = $AD8A
CHKNUM  = $AD8D
FRMEVL  = $AD9E
PARCHK  = $AEF1
CHKCOM  = $AEFD
SNERR   = $AF08
IQERR   = $B248
FRESTR  = $B6A3
GETBYT  = $B79E
QINT    = $BC9B
GIVAYF  = $B391
NORMAL  = $B8D7
STROUT  = $AB1E
SCRTCH  = $A644                 ; NEW
READYX  = $E386
MEMTOP  = $FF99
MEMSIZ  = $37
FRETOP  = $33
ROMERR  = $E38B

SETLFS  = $FFBA
SETNAM  = $FFBD
OPEN    = $FFC0
CLOSE   = $FFC3
CHKIN   = $FFC6
CLRCHN  = $FFCC
CHRIN   = $FFCF
READST  = $FFB7

ERR_NOTFOUND = 30
ERR_LOCKED   = 31
ERR_NOVX80   = 32
FIRSTTOK = $CC
FIRSTFN  = $E5
LASTFN   = $E9
VTEXTTOK = $EA                  ; the first token after v1's, a statement
LASTTOK  = $EA

VX80    = $9000                 ; VX80's entry points: 80 columns, then 40
VX80SIG = VX80 + 9              ; "VX80" after its three JMPs

ZP      = $FB                   ; $FB-$FE
XBUF    = $CF00                 ; VLOAD and XPOKE buffer; XPEEK uses $CFFF
LFN     = 14                    ; VLOAD's logical file

P1L     = VICX_P1_ADDRL
P1M     = VICX_P1_ADDRM
P1H     = VICX_P1_ADDRH
P1D     = VICX_P1_DATA
STEP1   = VICX_STEP_1

; =======================================================================
; Installer at $0801

.segment "LOADADDR"
        .word $0801

.segment "EXEHDR"
        .word @next
        .word 10                ; 10 SYS 2061
        .byte $9E, "2061", 0
@next:  .word 0

.import __WEDGE_LOAD__, __WEDGE_RUN__, __WEDGE_SIZE__
.import __WEDGELO_LOAD__, __WEDGELO_RUN__, __WEDGELO_SIZE__
LOWTOP = __WEDGELO_RUN__          ; BASIC's top of memory

.segment "STUB"
        ldx #0
        jsr copy
        ldx #5
        jsr copy
        ldx #11                 ; the wedge's vectors to $0300-$030B
@vec:   lda vectors,x
        sta $0300,x
        dex
        bpl @vec
        ldx #<__WEDGELO_RUN__   ; BASIC (and the KERNAL) end below the back end
        ldy #>__WEDGELO_RUN__
        stx MEMSIZ
        sty MEMSIZ+1
        clc
        jsr MEMTOP
        lda #<banner
        ldy #>banner
        jsr STROUT
        jsr SCRTCH
        jmp READYX

; copy part X (0 = the $C000 part, 5 = the low part) in whole pages
copy:   ldy #0
@set:   lda parts,x
        sta ZP,y
        inx
        iny
        cpy #4
        bne @set
        lda parts,x
        tax
        ldy #0
@copy:  lda (ZP),y
        sta (ZP+2),y
        iny
        bne @copy
        inc ZP+1
        inc ZP+3
        dex
        bne @copy
        rts

parts:  .word __WEDGE_LOAD__, __WEDGE_RUN__
        .byte >(__WEDGE_SIZE__ + 255)
        .word __WEDGELO_LOAD__, __WEDGELO_RUN__
        .byte >(__WEDGELO_SIZE__ + 255)

banner: .byte 13, "VIC-X BASIC 1.0", 13, 0

; =======================================================================
; The wedge at $C000

.segment "WEDGE"

; $C000: the values for $0300-$030B (IERROR, IMAIN, ICRNCH, IQPLOP, IGONE,
; IEVAL)
vectors:
        .word ierror, $A483, crunch, qplop, igone, ieval


; --- IERROR: messages for errors 30 to 32 ------------------------------
ierror: txa
        bmi @rom
        cpx #ERR_NOTFOUND
        bcc @rom
        cpx #ERR_NOVX80 + 1
        bcs @rom
        lda msglo - ERR_NOTFOUND,x
        sta INDEX
        lda msghi - ERR_NOTFOUND,x
        sta INDEX+1
        jmp ERRMSG
@rom:   jmp ROMERR

msg30:  .byte "VIC-X NOT FOUN", 'D' | $80
msg31:  .byte "VIC-X LOCKE", 'D' | $80
msg32:  .byte "VX80 NOT FOUN", 'D' | $80
msglo:  .byte <msg30, <msg31, <msg32
msghi:  .byte >msg30, >msg31, >msg32

; --- ICRNCH: the tokeniser ----------------------------------------------
; The ROM's CRUNCH ($A57C) with our keyword table searched before the
; ROM's, and $hex constants copied as they are, so that hex letters are
; never crunched (DEF in $DEF0).  A '$' starts a constant only where it
; cannot end a string variable's name: not after a letter or a digit.
crunch: lda MEMSIZ+1               ; a host install leaves BASIC's top at
        cmp #>LOWTOP + 1        ; $A000: lower it to the back end (once;
        bcc @top                ; a program's own lower top is kept)
        ldx #<LOWTOP
        ldy #>LOWTOP
        stx MEMSIZ
        sty MEMSIZ+1
        stx FRETOP
        sty FRETOP+1
        clc
        jsr MEMTOP
@top:   ldx TXTPTR
        ldy #4
        sty DORES
        lda #0
        sta hexmode
@loop:  lda BUF,x
        bpl @plain
        cmp #$FF                ; pi
        jeq @store
        inx                     ; other shifted characters are dropped
        bne @loop
@plain: bit hexmode
        bpl @nohex
        jsr ishex
        lda BUF,x
        jcc @store              ; a hex digit: as it is
        lsr hexmode
@nohex: cmp #' '
        jeq @store
        sta ENDCHR
        cmp #'"'
        jeq @quote
        bit DORES
        jvs @store              ; DATA
        cmp #'?'
        bne @noq
        lda #$99                ; PRINT
        bne @store
@noq:   cmp #'0'
        bcc @kw
        cmp #'<'
        bcc @store              ; digits, ':' and ';'
@kw:    cmp #'$'
        bne @search
        lda BUF-1,x             ; after a letter or digit it ends a name
        jsr isalnum
        lda #'$'
        bcc @store
        sec
        ror hexmode
        bne @store
@search:
        sty CRSAVE
        ldy #0                  ; our table first
        sty COUNT
        dey
        stx TXTPTR
        dex
@o1:    iny
        inx
@o2:    lda BUF,x
        sec
        sbc kwtab,y
        beq @o1
        cmp #$80
        bne @onext
        lda BUF,x               ; a shifted letter: an abbreviation.  Ours
        bmi @onext              ; have none, so lI, pR, sP stay the ROM's
        lda COUNT
        clc
        adc #FIRSTTOK
        bne @found
@onext: ldx TXTPTR
        inc COUNT
@o3:    iny
        lda kwtab-1,y
        bpl @o3
        lda kwtab,y
        bne @o2
        ldy #0                  ; then the ROM's
        sty COUNT
        dey
        dex
@r1:    iny
        inx
@r2:    lda BUF,x
        sec
        sbc ROMKW,y
        beq @r1
        cmp #$80
        bne @rnext
        ora COUNT
        bne @found
@rnext: ldx TXTPTR
        inc COUNT
@r3:    iny
        lda ROMKW-1,y
        bpl @r3
        lda ROMKW,y
        bne @r2
        lda BUF,x               ; not a keyword
@found: ldy CRSAVE
@store: inx
        iny
        sta BUF-5,y
        lda BUF-5,y
        beq @done
        sec
        sbc #':'
        beq @setd
        cmp #$83 - ':'          ; DATA
        bne @nod
@setd:  sta DORES
@nod:   sec
        sbc #$8F - ':'          ; REM
        jne @loop
        sta ENDCHR
@rem:   lda BUF,x
        beq @store
        cmp ENDCHR
        beq @store
@quote: iny
        sta BUF-5,y
        inx
        bne @rem
@done:  sta BUF-3,y
        dec TXTPTR+1
        lda #$FF
        sta TXTPTR
        rts

; C clear if A is '0'-'9' or 'A'-'F'; the digit's value in A
ishex:  cmp #'0'
        bcc @no
        cmp #'9' + 1
        bcc @dig
        cmp #'A'
        bcc @no
        cmp #'F' + 1
        bcs @no
        sbc #'A' - 10 - 1       ; C clear here
        clc
        rts
@dig:   sbc #'0' - 1
        clc
        rts
@no:    sec
        rts

; C clear if A is a letter or a digit
isalnum:
        cmp #'0'
        bcc @no
        cmp #'9' + 1
        bcc @yes
        cmp #'A'
        bcc @no
        cmp #'Z' + 1
        bcs @no
@yes:   clc
        rts
@no:    sec
        rts

; --- IQPLOP: LIST -------------------------------------------------------
qplop:  bpl @rom
        cmp #$FF
        beq @rom
        bit DORES
        bmi @rom                ; in quotes
        cmp #FIRSTTOK
        bcc @rom
        cmp #LASTTOK + 1
        bcs @rom
        sbc #FIRSTTOK - 2       ; C clear: A = token - FIRSTTOK + 1
        tax
        sty LSTPOS
        ldy #$FF
@skip:  dex
        beq @print
@s2:    iny
        lda kwtab,y
        bpl @s2
        bmi @skip
@print: iny
        lda kwtab,y
        bmi @last
        jsr $AB47
        jmp @print
@last:  jmp QPLOPCH
@rom:   jmp QPLOP

; --- IGONE: statements --------------------------------------------------
igone:  jsr CHRGET
        cmp #FIRSTTOK
        bcc @rom
        cmp #FIRSTFN
        bcc @stmt
        cmp #VTEXTTOK
        bne @rom
        clc                     ; (@run wants C clear)
@stmt:  jsr @run
        jmp NEWSTT
@rom:   jsr CHRGOT
        jmp GONE3
@run:   sbc #FIRSTTOK - 1       ; C clear
        asl
        tax
        lda stmts+1,x
        pha
        lda stmts,x
        pha
        jmp CHRGET              ; past the token; "returns" to the handler

; --- IEVAL: functions and $hex ------------------------------------------
ieval:  lda #0
        sta VALTYP
        jsr CHRGET
        cmp #'$'
        beq hexnum
        cmp #FIRSTFN
        bcc @rom
        cmp #LASTFN + 1
        bcs @rom
        pha
        jsr CHRGET              ; to the '('
        jsr PARCHK
        jsr CHKNUM
        pla
        sbc #FIRSTFN - 1        ; C clear after CHKNUM
        asl
        tax
        lda funcs+1,x
        pha
        lda funcs,x
        pha
        rts
@rom:   jsr CHRGOT
        jmp EVALX

; $ and up to six hex digits
hexnum: lda #0
        sta FACHO+1
        sta FACHO+2
        sta FACHO+3
        ldx #7
@next:  jsr CHRGET
        jsr ishex
        bcs @end
        dex
        beq @iq
        ldy #4
@shift: asl FACHO+3
        rol FACHO+2
        rol FACHO+1
        dey
        bne @shift
        ora FACHO+3
        sta FACHO+3
        bne @next
        beq @next
@end:   cpx #7
        beq @sn
        jmp float24
@iq:    jmp IQERR
@sn:    jmp SNERR

; FAC = the unsigned 24-bit value in FACHO+1..FACHO+3
float24:
        lda #0
        sta FACHO
        sta FACSGN
        sta FACOV
        sta VALTYP
        lda #$A0
        sta FACEXP
        jmp NORMAL

; FAC = A (0-255)
retA:   tay
        lda #0
        jmp GIVAYF

; =======================================================================
; Argument helpers

; Evaluate a number 0-$FFFFFF into FACHO+1..+3 (high first)
getnum: jsr FRMNUM
fac24:  lda FACSGN
        bmi iq
        lda FACEXP
        cmp #$99
        bcs iq
        jmp QINT

; FAC as 0-255 in A
facbyte:
        jsr fac24
        lda FACHO+1
        ora FACHO+2
        bne iq
        lda FACHO+3
        rts

iq:     jmp IQERR
sn:     jmp SNERR

; Read min (A) to max (X) comma-separated numbers into al/am/ah, count in argc
args:   sta amin
        stx amax
        lda #0
        sta argc
        jsr CHRGOT
        beq @end
@loop:  jsr getnum
        ldx argc
        lda FACHO+3
        sta al,x
        lda FACHO+2
        sta am,x
        lda FACHO+1
        sta ah,x
        inc argc
        ldx argc
        cpx amax
        beq @end
        jsr CHRGOT
        cmp #','
        bne @end
        jsr CHRGET
        jmp @loop
@end:   lda argc
        cmp amin
        bcc sn
        rts

; argument X as a byte in A
argb:   lda am,x
        ora ah,x
        bne iq
        lda al,x
        rts

; argument X as 0-65535: A low, Y high
argw:   lda ah,x
        bne iq
        ldy am,x
        lda al,x
        rts

; argument X as a coordinate 0-4095: A low, Y high
argc12: jsr argw
        cpy #$10
        bcs iq
        rts

; argument X as a port address (0-$3FFFF) into pa
argpa:  lda ah,x
        cmp #4
        bcs iq
        sta pa+2
        lda am,x
        sta pa+1
        lda al,x
        sta pa
        rts

; --- VIC-X access -------------------------------------------------------

; C set when VIC-X is unlocked (by VXON) and answers with its ID
isvx:   lda vxflag
        beq @no
        lda VICX_ID0
        cmp #VICX_KEY1
        bne @no
        lda VICX_ID1
        cmp #VICX_KEY2
        bne @no
        sec
        rts
@no:    clc
        rts

chk:    jsr isvx
        bcc locked
        rts
locked: ldx #ERR_LOCKED
        jmp ERROR

; port 1 to pa with step code A
setpa:  ora pa+2                 ; (pa+2 is 0-3; tmp is left alone)
        pha
        lda pa
        sta P1L
        lda pa+1
        sta P1M
        pla
        sta P1H                 ; the high byte last, as in the spec
        rts

; port 1 to the register $2YYXX, step 1
setreg: stx P1L
        sty P1M
        lda #2 | STEP1
        sta P1H
        rts

; port 1 to sprite entry A (0-127) plus X, step 1
setspr: sta spt                 ; (tmp is left alone)
        lsr
        lsr
        lsr
        lsr
        lsr
        ora #$04
        tay
        lda spt
        asl
        asl
        asl
        stx spt
        ora spt
        tax
        jmp setreg

; --- DMA descriptor 3 ---------------------------------------------------
dclear: ldx #30
        lda #0
@l:     sta desc,x
        dex
        bpl @l
        lda #VICX_DMA_NONE
        sta desc+VICX_D_NEXT
        rts

drun:   jsr dwait
        ldx #<(VICX_DMADESC + 96)
        ldy #>(VICX_DMADESC + 96)
        jsr setreg
        ldx #0
@l:     lda desc,x
        sta P1D
        inx
        cpx #31
        bne @l
        lda #3
        sta VICX_DMA_CMD
dwait:  lda VICX_DMA_CMD
        bmi dwait
        rts

; =======================================================================
; Statements.  Each starts with CHRGOT on the first character after its
; token, and parses all its arguments before it touches VIC-X (a function
; in an argument may use port 1 too).

; VXON
vxon:   sei
        lda #VICX_KEY1
        sta VICX_UNLOCK
        lda #VICX_KEY2
        sta VICX_UNLOCK
        lda #VICX_KEY3
        sta VICX_UNLOCK
        cli
        lda #1
        sta vxflag
        jsr isvx
        bcs @ok
        lda #VICX_RELOCK
        sta VICX_UNLOCK
        sta vxflag
        ldx #ERR_NOTFOUND
        jmp ERROR
@ok:    rts

; VXOFF
vxoff:  jsr isvx
        bcc @off
        lda #0
        sta VICX_CTRL
        sta VICX_UNLOCK
@off:   lda #0
        sta vxflag
        sta dbpp
        rts

; VCTRL n
vctrl:  lda #1
        tax
        jsr args
        jsr chk
        ldx #0
        jsr argb
        sta VICX_CTRL
        rts

; PRIO l0,l1,vic,spr
prio:   lda #4
        tax
        jsr args
        jsr chk
        lda #0
        sta tmp
        ldx #3
@l:     jsr argb
        cmp #4
        bcs iq2
        asl tmp
        asl tmp
        ora tmp
        sta tmp
        dex
        bpl @l
        ldx #<VICX_ORDER
        ldy #>VICX_ORDER
        jsr setreg
        lda tmp
        sta P1D
        rts
iq2:    jmp IQERR

; WIDE l,r,t,b
wide:   lda #4
        tax
        jsr args
        jsr chk
        ldx #<VICX_WIDE_LEFT
        ldy #>VICX_WIDE_LEFT
        jsr setreg
        ldx #0
@l:     jsr argb
        sta P1D
        inx
        cpx #4
        bne @l
        rts

; PAL i,r,g,b
pal:    lda #4
        tax
        jsr args
        jsr chk
        ldx #0
        jsr argb
        jsr palreg
        ldx #1
@l:     jsr argb
        sta P1D
        inx
        cpx #4
        bne @l
        rts

; port 1 to palette entry A, step 1
palreg: tay
        asl
        asl
        tax
        tya
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        tay
        jmp setreg

; PALSAVE
palsave:
        jsr chk
        jsr dclear
        lda #VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM
        sta desc+VICX_D_FLAGS
        lda #$02
        sta desc+VICX_D_SRC+2   ; $20000
        lda #$FC
        sta desc+VICX_D_DST+1
        lda #$01
        sta desc+VICX_D_DST+2   ; $1FC00
        lda #$04
        sta desc+VICX_D_LEN+1   ; 1024
        jmp drun

; PALFADE first,last,level
palfade:
        lda #3
        tax
        jsr args
        jsr chk
        ldx #2
        jsr argb
        cmp #17
        jcs iq2
        sta level
        ldx #1
        jsr argb
        sta last
        ldx #0
        jsr argb
        cmp last
        beq @ok
        jcs iq2
@ok:    sta cur
@entry: lda cur                 ; saved colour from $1FC00 + 4 * i
        asl
        asl
        sta P1L
        lda cur
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        ora #$FC
        sta P1M
        lda #1 | STEP1
        sta P1H
        ldx #0
@rd:    lda P1D
        jsr scale
        sta rgb,x
        inx
        cpx #3
        bne @rd
        lda cur
        jsr palreg
        ldx #0
@wr:    lda rgb,x
        sta P1D
        inx
        cpx #3
        bne @wr
        lda cur
        cmp last
        beq @done
        inc cur
        bne @entry
@done:  rts

; A * level / 16
scale:  sta tmp
        lda #0
        sta tmp+1
        sta tmp+2
        ldy level
        beq @end
@add:   lda tmp+1
        clc
        adc tmp
        sta tmp+1
        bcc :+
        inc tmp+2
:       dey
        bne @add
@end:   lda tmp+2
        ldy #4
@sh:    lsr
        ror tmp+1
        dey
        bne @sh
        lda tmp+1
        rts

; LAYER n,mode,base[,tiles[,mapw,maph[,stride[,bank]]]]
layer:  lda #3
        ldx #8
        jsr args
        lda argc
        cmp #5
        jeq sn2
        jsr chk
layerx: ldx #0                  ; (VMODE comes in here with the arguments set)
        jsr argb
        cmp #2
        jcs iq2
        sta lnum
        ldx #31                 ; the 32 bytes, from defaults
        lda #0
@clr:   sta lbuf,x
        dex
        bpl @clr
        lda #$FF
        sta lbuf+VICX_L_CURSY   ; text: no cursor
        ldx #1
        jsr argb
        sta lbuf+VICX_L_MODE
        jsr layinfo
        ldx #2
        jsr argvram
        sta lbuf+VICX_L_BASE
        sty lbuf+VICX_L_BASE+1
        stx lbuf+VICX_L_BASE+2
        lda argc
        cmp #4
        bcc @dflt
        ldx #3
        jsr argvram
        sta lbuf+VICX_L_TILEBASE
        sty lbuf+VICX_L_TILEBASE+1
        stx lbuf+VICX_L_TILEBASE+2
        lda argc
        cmp #6
        bcc @dflt
        ldx #5
        jsr mapcode
        asl
        asl
        sta lbuf+VICX_L_MAPSIZE
        ldx #4
        jsr mapcode
        ora lbuf+VICX_L_MAPSIZE
        sta lbuf+VICX_L_MAPSIZE
@dflt:  lda lstride             ; stride: the mode's own unless given
        sta lbuf+VICX_L_STRIDE
        lda lstride+1
        sta lbuf+VICX_L_STRIDE+1
        lda argc
        cmp #7
        bcc @wr
        ldx #6                  ; 0-1024
        jsr argw
        cpy #4
        bcc :+
        bne iq3
        cmp #0
        bne iq3
:
        sta lbuf+VICX_L_STRIDE
        sty lbuf+VICX_L_STRIDE+1
        lda argc
        cmp #8
        bcc @wr
        ldx #7
        jsr argb
        sta lbuf+VICX_L_PALBANK
@wr:    lda lnum                ; to $20800 + 32 * n
        lsr
        ror
        ror
        ror
        tax
        ldy #$08
        jsr setreg
        ldx #0
@w:     lda lbuf,x
        sta P1D
        inx
        cpx #32
        bne @w
        lda lbpp                ; a bitmap becomes the drawing layer
        beq @nodraw
        sta dbpp
        lda lshift
        sta dshift
        lda lwidth
        sta dw
        lda lwidth+1
        sta dw+1
        ldx #2
@cp:    lda lbuf+VICX_L_BASE,x
        sta dbase,x
        dex
        bpl @cp
        lda lbuf+VICX_L_STRIDE
        sta dstride
        lda lbuf+VICX_L_STRIDE+1
        sta dstride+1
        lda lnum
        sta dlayer
        rts
@nodraw:
        lda lnum                ; no longer drawable
        cmp dlayer
        bne @x
        lda #0
        sta dbpp
@x:     rts
sn2:    jmp SNERR
iq3:    jmp IQERR

; argument X as a VRAM address (0-$1FFFF): A low, Y middle, X high
argvram:
        lda ah,x
        cmp #2
        bcs iq3
        pha
        ldy am,x
        lda al,x
        sta tmp
        pla
        tax
        lda tmp
        rts

; argument X as a map size 32/64/128/256: its code 0-3 in A
mapcode:
        jsr argw
        cpy #1
        beq @256
        cpy #0
        bne iq3
        ldy #2
        cmp #32
        beq @c0
        cmp #64
        beq @c1
        cmp #128
        bne iq3
        tya
        rts
@256:   cmp #0
        bne iq3
        lda #3
        rts
@c1:    lda #1
        rts
@c0:    lda #0
        rts

; Mode byte A: lbpp (0: tiles or text), lshift (log2 pixels a byte),
; lwidth in pixels, lstride (bytes a line; text: cells)
layinfo:
        sta tmp
        lda #<320
        sta lwidth
        lda #>320
        sta lwidth+1
        lda tmp
        bpl @lores
        asl lwidth              ; hires: 640
        rol lwidth+1
@lores: lda tmp
        and #VICX_LMODE_DOUBLE
        beq @single
        lsr lwidth+1
        ror lwidth
@single:
        lda tmp
        and #VICX_LMODE_EXT
        beq @v1
        lsr
        lsr
        lsr
        lsr
        lsr
        tax                     ; 1 2-bit, 2 text, 3 1-bit
        lda extbpp-1,x
        ldy extshift-1,x
        jmp @set
@v1:    lda tmp
        and #3
        tax
        lda v1bpp,x
        ldy v1shift,x
@set:   sta lbpp
        sty lshift
        lda lwidth              ; stride = width >> shift
        sta lstride
        lda lwidth+1
        sta lstride+1
        cpy #0
        beq @done
@sh:    lsr lstride+1
        ror lstride
        dey
        bne @sh
@done:  rts

v1bpp:   .byte 0, 0, 4, 8
v1shift: .byte 0, 0, 1, 0
extbpp:  .byte 2, 0, 1
extshift: .byte 2, 3, 3

; SCROLL n,x,y
scroll: lda #3
        tax
        jsr args
        jsr chk
        ldx #0
        jsr argb
        cmp #2
        jcs iq3
        lsr
        ror
        ror
        ror
        ora #VICX_L_SCROLLX
        tax
        ldy #$08
        jsr setreg
        ldx #1
        jsr argw
        sta P1D
        sty P1D
        ldx #2
        jsr argw
        sta P1D
        sty P1D
        rts

; TILE n,col,row,t[,flags]
tile:   lda #4
        ldx #5
        jsr args
        jsr chk
        ldx #0
        jsr argb
        cmp #2
        jcs iq4
        lsr
        ror
        ror
        ror
        ora #VICX_L_MAPSIZE
        tax
        ldy #$08
        jsr setreg
        lda P1D                 ; map size, then the base
        sta tmp+2
        lda P1D
        sta pa
        lda P1D
        sta pa+1
        lda P1D
        sta pa+2
        ldx #1
        jsr argb
        sta tmp                 ; column
        ldx #2
        jsr argb                ; row * map width
        sta tmp+1
        lda #0
        sta tmp+3
        lda tmp+2
        and #3
        clc
        adc #5
        tay
@mw:    asl tmp+1
        rol tmp+3
        dey
        bne @mw
        lda tmp+1               ; + column, * 2, + base
        clc
        adc tmp
        sta tmp+1
        bcc :+
        inc tmp+3
:       asl tmp+1
        rol tmp+3
        lda tmp+1
        clc
        adc pa
        sta pa
        lda tmp+3
        adc pa+1
        sta pa+1
        bcc :+
        inc pa+2
:       ldx #3
        jsr argw
        cpy #4
        bcs iq4
        sta tmp
        sty tmp+1
        lda argc
        cmp #5
        bcc @noflag
        ldx #4
        jsr argb
        tax
        and #3                  ; flip X/Y to bits 10-11
        asl
        asl
        ora tmp+1
        sta tmp+1
        txa
        and #$F0                ; palette bank to bits 12-15
        ora tmp+1
        sta tmp+1
@noflag:
        lda #STEP1
        jsr setpa
        lda tmp
        sta P1D
        lda tmp+1
        sta P1D
        rts
iq4:    jmp IQERR

; VMODE m[,layer[,base]]
vmode:  lda #1
        ldx #3
        jsr args
        jsr chk
        ldx #0
        jsr argb
        cmp #10
        bcs iq4
        sta tmp+3
        lda #0                  ; layer
        ldx argc
        cpx #2
        bcc :+
        ldx #1
        jsr argb
        cmp #2
        bcs iq4
:       sta lnum
        tax
        lda ctrlbit,x
        sta tmp+2
        lda tmp+3
        bne @on
        lda tmp+2               ; mode 0: layer off
        eor #$FF
        and VICX_CTRL
        sta VICX_CTRL
        lda lnum
        cmp dlayer
        bne @x
        lda #0
        sta dbpp
@x:     rts
@on:    ldx tmp+3               ; v3 presets need their features
        lda vmfeat,x
        beq @feat
        sta tmp
        lda VICX_CAP_FEAT
        bpl iq4
        lda VICX_CAP_FEAT2
        and tmp
        cmp tmp
        bne iq4
@feat:  ldx #4                  ; arguments 3-7: 0, map 32 x 32
        lda #0
@z:     sta al+3,x
        sta am+3,x
        sta ah+3,x
        dex
        bpl @z
        lda #32
        sta al+4
        sta al+5
        lda argc                ; base: given, or 0 / $10000
        cmp #3
        bcs @base
        lda #0
        sta al+2
        sta am+2
        lda lnum
        sta ah+2
@base:  lda lnum                ; LAYER's arguments
        sta al
        lda #0
        sta am
        sta ah
        sta am+1
        sta ah+1
        ldx tmp+3
        lda vmmode,x
        sta al+1
        lda #3
        sta argc
        cpx #4
        bne @lay
        lda al+2                ; tiles: map at base, tiles at base + $2000,
        sta al+3                ; map 64 x 32
        lda am+2
        clc
        adc #$20
        sta am+3
        lda ah+2
        adc #0
        sta ah+3
        lda #64
        sta al+4
        lda #6
        sta argc
@lay:   cpx #9                  ; 1-bit: foreground entry 1
        bne @lay2
        lda #1
        sta al+7
        lda #8
        sta argc
@lay2:  lda tmp+2
        pha
        lda tmp+3
        pha
        lda argc
        cmp #8
        bne @call
        lda al+1                ; stride from the mode
        jsr layinfo
        lda lstride
        sta al+6
        lda lstride+1
        sta am+6
        lda #0
        sta ah+6
@call:  jsr layerx
        pla
        sta tmp+3
        pla
        ora #VICX_CTRL_BGTRANS  ; and the VIC-II background see-through
        ora VICX_CTRL
        sta VICX_CTRL
        lda tmp+3
        cmp #4
        beq @clrmap
        lda #0
        jmp vclsx
@clrmap:
        jsr dclear              ; the map: 4 KB of tile 0
        lda #VICX_DMA_FILL
        sta desc+VICX_D_OP
        lda #VICX_DMA_DST_VRAM
        sta desc+VICX_D_FLAGS
        ldx #2
@cb:    lda lbuf+VICX_L_BASE,x
        sta desc+VICX_D_DST,x
        dex
        bpl @cb
        lda #$10
        sta desc+VICX_D_LEN+1
        jmp drun

; =======================================================================
; The drawing back end, below BASIC's top of memory ($9800-$9FFF)

.segment "WEDGELO"

ctrlbit: .byte VICX_CTRL_L0, VICX_CTRL_L1
;            off   8-bit 4-bit dbl8  tiles hi4   2-bit hi2   hi1   1-bit
vmmode: .byte 0,    $03,  $02,  $0B,  $01,  $82,  $20,  $A0,  $E0,  $60
vmfeat: .byte 0,    0,    0,    0,    0,    $01,  $02,  $03,  $05,  $04

; VCLS [c]
vcls:   lda #0
        ldx #1
        jsr args
        jsr chk
        lda #0
        ldx argc
        beq vclsx
        ldx #0
        jsr argb
vclsx:  ldx dbpp
        beq iq5
        jsr replic
        pha
        jsr dclear
        pla
        sta desc+VICX_D_FILL
        lda #VICX_DMA_FILL
        sta desc+VICX_D_OP
        lda #VICX_DMA_DST_VRAM | VICX_DMA_2D
        sta desc+VICX_D_FLAGS
        ldx #2
@b:     lda dbase,x
        sta desc+VICX_D_DST,x
        dex
        bpl @b
        lda dstride
        sta desc+VICX_D_LEN
        sta desc+VICX_D_DSTRIDE
        lda dstride+1
        sta desc+VICX_D_LEN+1
        sta desc+VICX_D_DSTRIDE+1
        lda #200
        sta desc+VICX_D_HEIGHT
        jmp drun
iq5:    jmp IQERR

; colour A replicated across a byte at the drawing depth
replic: ldx dbpp
        and pmask8-1,x
        cpx #8
        beq @done
@r:     sta tmp
        stx tmp+1
@sh:    asl
        dex
        bne @sh
        ora tmp
        ldx tmp+1
        pha
        txa
        asl
        tax
        pla
        cpx #8
        bne @r
@done:  rts

pmask8: .byte $01, $03, 0, $0F, 0, 0, 0, $FF     ; by bits a pixel

; --- drawing ------------------------------------------------------------

; PLOT x,y,c
plot:   lda #3
        tax
        jsr args
        jsr chk
        jsr drawable
        ldx #0
        jsr argc12
        sta px
        sty px+1
        ldx #1
        jsr argc12
        sta py
        sty py+1
        ldx #2
        jsr argb
        sta pc
        jmp pset

drawable:
        lda dbpp
        beq iq5
        rts

; Port 1 at the byte of pixel (px, py), step 0; pos = its shift in the
; byte.  C set when the pixel is off the bitmap.
paddr:  lda py+1
        jne @off
        lda py
        cmp #200
        jcs @off
        lda px+1
        cmp dw+1
        bcc @in
        jne @off
        lda px
        cmp dw
        jcs @off
@in:    lda dbase               ; pa = base + y * stride
        sta pa
        lda dbase+1
        sta pa+1
        lda dbase+2
        sta pa+2
        lda dstride
        sta tmp
        lda dstride+1
        sta tmp+1
        lda #0
        sta tmp+2
        lda py
        sta tmp+3
@mul:   lsr tmp+3
        bcc @nadd
        lda pa
        clc
        adc tmp
        sta pa
        lda pa+1
        adc tmp+1
        sta pa+1
        lda pa+2
        adc tmp+2
        sta pa+2
@nadd:  asl tmp
        rol tmp+1
        rol tmp+2
        lda tmp+3
        bne @mul
        lda px                  ; + x >> shift
        sta tmp
        lda px+1
        sta tmp+1
        ldx dshift
        beq @add
@xs:    lsr tmp+1
        ror tmp
        dex
        bne @xs
@add:   lda pa
        clc
        adc tmp
        sta pa
        lda pa+1
        adc tmp+1
        sta pa+1
        bcc :+
        inc pa+2
:       ldx dshift              ; pos = (pmask - (x & pmask)) * bits
        lda pmasks,x
        sta tmp
        lda px
        and tmp
        eor tmp
        ldy dbpp                ; times bits a pixel (8: A is 0)
@pm:    cpy #2
        bcc @p
        asl
        pha
        tya
        lsr
        tay
        pla
        jmp @pm
@p:     sta pos
        lda #0                  ; step 0
        jsr setpa
        clc
        rts
@off:   sec
        rts

pmasks: .byte 0, 1, 3, 7        ; by shift

; set pixel (px, py) to pc
pset:   jsr paddr
        bcs @x
        lda dbpp
        cmp #8
        bne @sub
        lda pc
        sta P1D
@x:     rts
@sub:   tax                     ; value mask << pos
        lda pmask8-1,x
        and pc
        sta tmp
        lda pmask8-1,x
        ldx pos
        beq @n
@s:     asl
        asl tmp
        dex
        bne @s
@n:     eor #$FF
        and P1D
        ora tmp
        sta P1D
        rts

; LINE x1,y1,x2,y2,c
line:   lda #5
        tax
        jsr args
        jsr chk
        jsr drawable
        jsr getline
        jmp drawline

getline:
        ldx #0
@l:     txa
        pha
        jsr argc12
        sta tmp
        pla
        tax
        asl
        tay
        lda tmp
        sta lx1,y
        lda am,x
        sta lx1+1,y
        inx
        cpx #4
        bne @l
        ldx #4
        jsr argb
        sta pc
        rts

; Bresenham from (lx1, ly1) to (lx2, ly2), colour pc
drawline:
        lda lx2                 ; dx = |x2 - x1|, sx
        sec
        sbc lx1
        sta ddx
        lda lx2+1
        sbc lx1+1
        sta ddx+1
        ldx #1
        ldy #0
        bcs @xp
        jsr negdx
        ldx #$FF
        ldy #$FF
@xp:    stx lsx
        sty lsx+1
        lda ly2                 ; dy = -|y2 - y1|, sy
        sec
        sbc ly1
        sta ddy
        lda ly2+1
        sbc ly1+1
        sta ddy+1
        ldx #1
        ldy #0
        bcc @yn
        jsr negdy               ; dy >= 0: negate it
        jmp @ys
@yn:    ldx #$FF
        ldy #$FF
@ys:    stx lsy
        sty lsy+1
        lda ddx                 ; err = dx + dy
        clc
        adc ddy
        sta lerr
        lda ddx+1
        adc ddy+1
        sta lerr+1
        lda lx1
        sta px
        lda lx1+1
        sta px+1
        lda ly1
        sta py
        lda ly1+1
        sta py+1
@loop:  jsr pset
        lda px
        cmp lx2
        bne @go
        lda px+1
        cmp lx2+1
        bne @go
        lda py
        cmp ly2
        bne @go
        lda py+1
        cmp ly2+1
        jeq @done
@go:    lda lerr                ; e2 = 2 * err
        asl
        sta le2
        lda lerr+1
        rol
        sta le2+1
        lda le2                 ; e2 >= dy: err += dy, x += sx
        cmp ddy
        lda le2+1
        sbc ddy+1
        bvc :+
        eor #$80
:       bmi @noy
        lda lerr
        clc
        adc ddy
        sta lerr
        lda lerr+1
        adc ddy+1
        sta lerr+1
        lda px
        clc
        adc lsx
        sta px
        lda px+1
        adc lsx+1
        sta px+1
@noy:   lda ddx                 ; e2 <= dx: err += dx, y += sy
        cmp le2
        lda ddx+1
        sbc le2+1
        bvc :+
        eor #$80
:       bmi @loop
        lda lerr
        clc
        adc ddx
        sta lerr
        lda lerr+1
        adc ddx+1
        sta lerr+1
        lda py
        clc
        adc lsy
        sta py
        lda py+1
        adc lsy+1
        sta py+1
        jmp @loop
@done:  rts

negdx:  lda #0
        sec
        sbc ddx
        sta ddx
        lda #0
        sbc ddx+1
        sta ddx+1
        rts
negdy:  lda #0
        sec
        sbc ddy
        sta ddy
        lda #0
        sbc ddy+1
        sta ddy+1
        rts

; BOX x1,y1,x2,y2,c[,f]
box:    lda #5
        ldx #6
        jsr args
        jsr chk
        jsr drawable
        jsr getline
        lda #0
        sta bsave
        lda argc
        cmp #6
        bcc @outline
        ldx #5
        jsr argb
        cmp #0
        bne fillbox
@outline:
        jsr @copy               ; (x1,y1)-(x2,y1)
        lda ly1
        sta ly2
        lda ly1+1
        sta ly2+1
        jsr drawline
        jsr @copy               ; (x2,y1)-(x2,y2)
        lda lx2
        sta lx1
        lda lx2+1
        sta lx1+1
        jsr drawline
        jsr @copy               ; (x1,y2)-(x2,y2)
        lda ly2
        sta ly1
        lda ly2+1
        sta ly1+1
        jsr drawline
        jsr @copy               ; (x1,y1)-(x1,y2)
        lda lx1
        sta lx2
        lda lx1+1
        sta lx2+1
        jmp drawline
@copy:  ldx #7                  ; the corners, saved the first time
        lda bsave
        bne @rest
@save:  lda lx1,x
        sta bsave+1,x
        dex
        bpl @save
        lda #1
        sta bsave
        rts
@rest:  lda bsave+1,x
        sta lx1,x
        dex
        bpl @rest
        rts

; filled: x1 <= x2, y1 <= y2, clipped to the bitmap
fillbox:
        lda #0
        sta bsave
        ldx #0                  ; x
        jsr order
        ldx #2                  ; y
        jsr order
        lda lx1+1               ; nothing left inside?
        cmp dw+1
        bcc :+
        jne @x
        lda lx1
        cmp dw
        jcs @x
:       lda ly1+1
        jne @x
        lda ly1
        cmp #200
        jcs @x
        lda lx2+1               ; clip x2 to width - 1, y2 to 199
        cmp dw+1
        bcc @xok
        bne @xclip
        lda lx2
        cmp dw
        bcc @xok
@xclip: lda dw
        sec
        sbc #1
        sta lx2
        lda dw+1
        sbc #0
        sta lx2+1
@xok:   lda ly2+1
        bne @yclip
        lda ly2
        cmp #200
        bcc @yok
@yclip: lda #199
        sta ly2
        lda #0
        sta ly2+1
@yok:   lda lx2                 ; width and height
        sec
        sbc lx1
        sta bw
        lda lx2+1
        sbc lx1+1
        sta bw+1
        inc bw
        bne :+
        inc bw+1
:       lda ly2
        sec
        sbc ly1
        sta bh
        inc bh
        lda lx1
        sta px
        lda lx1+1
        sta px+1
        lda ly1
        sta py
        lda #0
        sta py+1
        lda dbpp
        cmp #8
        beq @dma
        lda VICX_CAP_FEAT       ; pixel blitter (X5)?
        bpl @rows
        lda VICX_CAP_FEAT2
        and #VICX_FEAT2_PIXBLIT
        beq @rows
        lda VICX_CAP_BLIT
        and #VICX_BLIT_PIXEL
        bne @dma
@rows:  lda ly1                 ; without it: a line per row
        sta ly2
        jsr drawline
        inc ly1
        dec bh
        bne @rows
@x:     rts
@dma:   jsr paddr
        jsr dclear
        ldx #2
@d:     lda pa,x
        sta desc+VICX_D_DST,x
        dex
        bpl @d
        lda bw
        sta desc+VICX_D_LEN
        lda bw+1
        sta desc+VICX_D_LEN+1
        lda bh
        sta desc+VICX_D_HEIGHT
        lda dstride
        sta desc+VICX_D_DSTRIDE
        lda dstride+1
        sta desc+VICX_D_DSTRIDE+1
        lda #VICX_DMA_DST_VRAM | VICX_DMA_2D
        sta desc+VICX_D_FLAGS
        lda pc
        sta desc+VICX_D_FILL
        ldx dbpp
        lda #VICX_DMA_FILL
        cpx #8
        beq @op
        lda depthc-1,x          ; PIXFILL: depth, first pixel
        sta desc+VICX_D_PIXMODE
        ldx dshift
        lda pmasks,x
        and px
        sta desc+VICX_D_DPIX
        lda #VICX_DMA_PIXFILL
@op:    sta desc+VICX_D_OP
        jmp drun

depthc: .byte VICX_PIX_1BIT, VICX_PIX_2BIT, 0, VICX_PIX_4BIT

; swap lx1/lx2 (X = 0) or ly1/ly2 (X = 2) so that the first is smaller
order:  lda lx2,x
        cmp lx1,x
        lda lx2+1,x
        sbc lx1+1,x
        bcs @ok
        lda lx1,x
        pha
        lda lx2,x
        sta lx1,x
        pla
        sta lx2,x
        lda lx1+1,x
        pha
        lda lx2+1,x
        sta lx1+1,x
        pla
        sta lx2+1,x
@ok:    rts

; --- sprites ------------------------------------------------------------

; SPRITE n,x,y[,pat,w,h[,attr]]
sprite: lda #3
        ldx #7
        jsr args
        lda argc
        cmp #4
        jeq sn3
        cmp #5
        jeq sn3
        jsr chk
        ldx #0
        jsr argb
        jmi iq6
        sta snum
        ldx #1
        jsr argxy
        sta sx
        sty sx+1
        ldx #2
        jsr argxy
        sta sy
        sty sy+1
        lda snum                ; read XL, XH, YL, YH
        ldx #0
        jsr setspr
        lda P1D
        lda P1D
        sta tmp                 ; XH
        lda P1D
        lda P1D
        sta tmp+1               ; YH
        lda argc
        cmp #3
        bne @define
        lda tmp                 ; move: keep size and flags
        and #$FC
        ora sx+1
        sta tmp
        lda tmp+1
        and #$FC
        ora sy+1
        sta tmp+1
        lda snum
        ldx #0
        jsr setspr
        lda sx
        sta P1D
        lda tmp
        sta P1D
        lda sy
        sta P1D
        lda tmp+1
        sta P1D
        rts
@define:
        ldx #3                  ; pattern / 32
        lda al,x
        and #$1F
        jne iq6
        lda ah,x
        cmp #2
        jcs iq6
        lda al,x
        sta tmp+2
        lda am,x
        sta tmp+3
        lda ah,x
        ldy #5
@p:     lsr
        ror tmp+3
        ror tmp+2
        dey
        bne @p
        lda #0
        sta sattr
        sta sattr+1
        lda argc
        cmp #7
        bcc :+
        ldx #6
        jsr argw
        sta sattr
        sty sattr+1
:       ldx #5                  ; XH: x 8-9, width, height, flips
        jsr sizecode
        asl
        asl
        sta tmp
        ldx #4
        jsr sizecode
        ora tmp
        asl
        asl
        ora sx+1
        sta tmp
        lda sattr+1
        and #3
        lsr
        ror
        ror
        ora tmp
        sta tmp
        lda sattr+1             ; YH: y 8-9, on, behind, groups kept
        and #4
        asl
        ora #VICX_S_ON
        ora sy+1
        sta sattr+1
        lda tmp+1
        and #$F0
        ora sattr+1
        sta tmp+1
        lda snum
        ldx #0
        jsr setspr
        lda sx
        sta P1D
        lda tmp
        sta P1D
        lda sy
        sta P1D
        lda tmp+1
        sta P1D
        lda tmp+2
        sta P1D
        lda tmp+3
        sta P1D
        lda sattr
        and #$3F
        sta P1D
        lda VICX_CTRL
        ora #VICX_CTRL_SPR
        sta VICX_CTRL
        rts
sn3:    jmp SNERR
iq6:    jmp IQERR

; argument X as 0-1023: A low, Y high
argxy:  jsr argw
        cpy #4
        bcs iq6
        rts

; argument X as a sprite size 8/16/32/64: its code 0-3 in A
sizecode:
        jsr argb
        ldy #3
@l:     cmp sizes,y
        beq @ok
        dey
        bpl @l
        bmi iq6
@ok:    tya
        rts
sizes:  .byte 8, 16, 32, 64

; =======================================================================

.segment "WEDGE"

iq10:   jmp IQERR

; SPROFF n[,m]
sproff: lda #1
        ldx #2
        jsr args
        jsr chk
        ldx #0
        jsr argb
        bmi iq10
        sta cur
        sta last
        lda argc
        cmp #2
        bcc @l
        ldx #1
        jsr argb
        bmi iq10
        cmp cur
        bcc iq10
        sta last
@l:     lda cur
        ldx #VICX_S_YH
        jsr setspr
        lda #2                  ; step 0
        sta P1H
        lda P1D
        and #~VICX_S_ON & $FF
        sta P1D
        lda cur
        cmp last
        beq @x
        inc cur
        bne @l
@x:     rts

; SPRGROUP n,groups,hits
sprgroup:
        lda #3
        tax
        jsr args
        jsr chk
        ldx #0
        jsr argb
        bmi iq10
        sta snum
        ldx #1
        jsr argb
        cmp #16
        jcs iq10
        asl
        asl
        asl
        asl
        sta tmp
        ldx #2
        jsr argb
        cmp #16
        jcs iq10
        sta tmp+1
        lda snum
        ldx #VICX_S_YH
        jsr setspr
        lda #2                  ; step 0
        sta P1H
        lda P1D
        and #$0F
        ora tmp
        sta P1D
        lda snum
        ldx #VICX_S_HITS
        jsr setspr
        lda tmp+1
        sta P1D
        rts

; --- memory and blitter -------------------------------------------------

; VPOKE a,b[,b...]
vpoke:  jsr getnum
        lda FACHO+1
        cmp #4
        bcs iq7
        sta vaddr+2
        lda FACHO+2
        sta vaddr+1
        lda FACHO+3
        sta vaddr
        jsr CHRGOT
        cmp #','
        bne sn4
@next:  jsr CHRGET
        jsr GETBYT
        stx tmp+3
        jsr chk
        ldx #2
@cp:    lda vaddr,x
        sta pa,x
        dex
        bpl @cp
        lda #STEP1
        jsr setpa
        lda tmp+3
        sta P1D
        inc vaddr
        bne :+
        inc vaddr+1
        bne :+
        inc vaddr+2
:       jsr CHRGOT
        cmp #','
        beq @next
        rts
sn4:    jmp SNERR
iq7:    jmp IQERR

; XPOKE a,b[,b...]: up to 255 bytes through $CF00
xpoke:  jsr getnum
        ldx #2
@cp:    lda FACHO+1,x
        sta vaddr,x
        dex
        bpl @cp
        ldy #0
        sty cur
        jsr CHRGOT
        cmp #','
        bne sn4
@next:  jsr CHRGET
        jsr GETBYT
        ldy cur
        txa
        sta XBUF,y
        inc cur
        beq iq7
        jsr CHRGOT
        cmp #','
        beq @next
        jsr chk
        jsr dclear
        lda #VICX_DMA_SRC_C64 | VICX_DMA_DST_XRAM
        sta desc+VICX_D_FLAGS
        lda #>XBUF
        sta desc+VICX_D_SRC+1
        lda vaddr+2             ; (vaddr is high byte first here)
        sta desc+VICX_D_DST
        lda vaddr+1
        sta desc+VICX_D_DST+1
        lda vaddr
        sta desc+VICX_D_DST+2
        lda cur
        sta desc+VICX_D_LEN
        jmp drun

; BLIT ss,src,ds,dst,len[,h,sstride,dstride[,trans]]
blit:   lda #5
        ldx #9
        jsr args
        lda argc
        cmp #6
        beq sn4
        cmp #7
        beq sn4
        jsr chk
        jsr dclear
        ldx #0
        jsr argspace
        sta desc+VICX_D_FLAGS
        ldx #2
        jsr argspace
        asl
        asl
        ora desc+VICX_D_FLAGS
        sta desc+VICX_D_FLAGS
        ldx #1
        ldy #VICX_D_SRC
        jsr argdesc3
        ldx #3
        ldy #VICX_D_DST
        jsr argdesc3
        ldx #4
        ldy #VICX_D_LEN
        jsr argdesc2
        lda argc
        cmp #8
        bcc @go
        lda desc+VICX_D_FLAGS
        ora #VICX_DMA_2D
        sta desc+VICX_D_FLAGS
        ldx #5
        ldy #VICX_D_HEIGHT
        jsr argdesc2
        ldx #6
        ldy #VICX_D_SSTRIDE
        jsr argdesc2
        ldx #7
        ldy #VICX_D_DSTRIDE
        jsr argdesc2
        lda argc
        cmp #9
        bcc @go
        ldx #8
        jsr argb
        sta desc+VICX_D_TRANS
        lda #VICX_DMA_MASKED
        sta desc+VICX_D_OP
@go:    jmp drun

; BFILL ds,dst,len,v[,h,dstride]
bfill:  lda #4
        ldx #6
        jsr args
        lda argc
        cmp #5
        jeq sn4
        jsr chk
        jsr dclear
        lda #VICX_DMA_FILL
        sta desc+VICX_D_OP
        ldx #0
        jsr argspace
        asl
        asl
        sta desc+VICX_D_FLAGS
        ldx #1
        ldy #VICX_D_DST
        jsr argdesc3
        ldx #2
        ldy #VICX_D_LEN
        jsr argdesc2
        ldx #3
        jsr argb
        sta desc+VICX_D_FILL
        lda argc
        cmp #6
        bcc @go
        lda desc+VICX_D_FLAGS
        ora #VICX_DMA_2D
        sta desc+VICX_D_FLAGS
        ldx #4
        ldy #VICX_D_HEIGHT
        jsr argdesc2
        ldx #5
        ldy #VICX_D_DSTRIDE
        jsr argdesc2
@go:    jmp drun

; argument X as a space code 0-2
argspace:
        jsr argb
        cmp #3
        bcs iq8
        rts

; argument X (24 bits) into the descriptor at Y
argdesc3:
        lda ah,x
        sta desc+2,y
argdesc2c:
        lda am,x
        sta desc+1,y
        lda al,x
        sta desc,y
        rts

; argument X (0-65535) into the descriptor at Y
argdesc2:
        lda ah,x
        bne iq8
        beq argdesc2c
iq8:    jmp IQERR

; VSYNC [n]
vsync:  lda #0
        ldx #1
        jsr args
        jsr chk
        lda #1
        ldx argc
        beq @n
        ldx #0
        jsr argb
@n:     tax
        beq @x
@f:     lda VICX_FRAME
@w:     cmp VICX_FRAME
        beq @w
        dex
        bne @f
@x:     rts

; VLOAD "name",dev,ds,dst[,skip]
vload:  jsr FRMEVL
        jsr FRESTR
        sta cur                 ; the name, to $CF00
        tay
        beq @copied
@cp:    dey
        lda (INDEX),y
        sta XBUF,y
        tya
        bne @cp
@copied:
        jsr CHKCOM
        lda #3
        ldx #4
        jsr args
        jsr chk
        ldx #0
        jsr argb
        sta tmp+2               ; device
        ldx #1
        jsr argspace
        beq iq8                 ; C64 RAM: use LOAD
        asl
        asl
        sta vflags
        ldx #3
        ldy #2                  ; skip the load address unless told
        lda argc
        cmp #4
        bcc :+
        jsr argb
        tay
:       sty tmp+3
        lda al+2
        sta vaddr
        lda am+2
        sta vaddr+1
        lda ah+2
        sta vaddr+2
        lda cur
        ldx #<XBUF
        ldy #>XBUF
        jsr SETNAM
        lda #LFN
        ldx tmp+2
        ldy #0
        jsr SETLFS
        jsr OPEN
        jcs @ioerr
        ldx #LFN
        jsr CHKIN
        jcs @ioerr
        lda #0
        sta veof
@skip:  ldx tmp+3
        beq @block
        jsr CHRIN
        dec tmp+3
        jsr vst
        bne @end
        beq @skip
@block: ldy #0
@rd:    sty cur
        jsr CHRIN
        ldy cur
        sta XBUF,y
        iny
        sty cur
        jsr vst
        bne @last
        ldy cur
        bne @rd
@last:  jsr dclear              ; the block, $CF00 to the destination
        lda vflags
        sta desc+VICX_D_FLAGS
        lda #>XBUF
        sta desc+VICX_D_SRC+1
        ldx #2
@d:     lda vaddr,x
        sta desc+VICX_D_DST,x
        dex
        bpl @d
        lda cur
        sta desc+VICX_D_LEN
        bne :+
        inc desc+VICX_D_LEN+1   ; 256
:       jsr drun
        lda desc+VICX_D_LEN
        clc
        adc vaddr
        sta vaddr
        lda desc+VICX_D_LEN+1
        adc vaddr+1
        sta vaddr+1
        bcc :+
        inc vaddr+2
:       lda veof
        beq @block
@end:   jsr CLRCHN
        lda #LFN
        jsr CLOSE
        lda verr
        beq @ok
        tax
        jmp ERROR
@ok:    rts
@ioerr: pha
        jsr CLRCHN
        lda #LFN
        jsr CLOSE
        pla
        tax
        jmp ERROR

; status after a read: Z clear at the end (EOF or an error, in verr)
vst:    lda #0
        sta verr
        jsr READST
        beq @x
        and #$83
        beq @eof
        ldx #4                  ; FILE NOT FOUND
        and #$80
        beq :+
        ldx #5                  ; DEVICE NOT PRESENT
:       stx verr
@eof:   lda #1
        sta veof
@x:     rts

; =======================================================================
; Functions.  Each gets its argument in FAC and returns a number in FAC.

; VPEEK(a)
vpeek:  jsr fac24
        lda FACHO+1
        cmp #4
        bcs iq9
        sta pa+2
        lda FACHO+2
        sta pa+1
        lda FACHO+3
        sta pa
        jsr chk
        lda #0
        jsr setpa
        lda P1D
        jmp retA
iq9:    jmp IQERR

; XPEEK(a)
xpeek:  jsr fac24
        jsr chk
        jsr dclear
        lda #VICX_DMA_SRC_XRAM | VICX_DMA_DST_C64
        sta desc+VICX_D_FLAGS
        lda FACHO+3
        sta desc+VICX_D_SRC
        lda FACHO+2
        sta desc+VICX_D_SRC+1
        lda FACHO+1
        sta desc+VICX_D_SRC+2
        lda #$FF
        sta desc+VICX_D_DST
        lda #>XBUF
        sta desc+VICX_D_DST+1
        lda #1
        sta desc+VICX_D_LEN
        jsr drun
        lda XBUF+$FF
        jmp retA

.segment "WEDGELO"             ; (VX is in the back end, for room)

; VX(n)
vx:     jsr facbyte
        cmp #9
        bcs iq11
        tax
        bne @cap
        jsr isvx                ; 0: present and unlocked, never an error
        lda #0
        rol
        jmp retA
@cap:   stx tmp
        jsr chk
        ldx tmp
        ldy vxregs-1,x
        lda $D000,y
        cpx #8
        bne @n8
        ldy VICX_CAP_FEAT       ; CAP_FEAT2 only when CAP_FEAT bit 7
        bmi @n8
        lda #0
@n8:    cpx #1
        bne @ret
        ldy #0                  ; VRAM in KB: 8 KB units * 8
        sty tmp
        asl
        rol tmp
        asl
        rol tmp
        asl
        rol tmp
        tay
        lda tmp
        jmp GIVAYF
@ret:   jmp retA

vxregs: .byte <VICX_CAP_VRAM, <VICX_CAP_XRAM, <VICX_CAP_SPR, <VICX_CAP_SPRLINE
        .byte <VICX_CAP_FEAT, <VICX_CAP_BLIT, <VICX_VERSION, <VICX_CAP_FEAT2
iq11:   jmp IQERR

.segment "WEDGE"

; HIT(n): the first sprite that collided with n, or -1; HIT(-1): pairs
hit:    lda FACSGN
        bpl @n
        jsr QINT                ; -1 only
        lda FACHO+3
        and FACHO+2
        and FACHO+1
        and FACHO
        cmp #$FF
        jne iq9
        jsr chk
        jsr colllist
        lda P1D
        jmp retA
@n:     jsr facbyte
        jmi iq9
        sta snum
        jsr chk
        jsr colllist
        lda P1D
        tax
        beq @none
@pair:  lda P1D
        ldy P1D
        cmp snum
        bne @b
        tya
        jmp retA
@b:     cpy snum
        jeq retA
        dex
        bne @pair
@none:  lda #$FF
        tay
        jmp GIVAYF

colllist:
        ldx #<VICX_COLLIST
        ldy #>VICX_COLLIST
        jmp setreg

; VBUSY(n)
vbusy:  jsr chk
        lda VICX_DMA_CMD
        asl
        lda #0
        rol
        jmp retA

; VTEXT 80 | 40: VX80's 80 or 40 columns (vx80/), if it is loaded at $9000
vtext:  ldy #3
@sig:   lda VX80SIG,y
        cmp vx80sig,y
        bne @nf
        dey
        bpl @sig
        jsr GETBYT
        cpx #80
        beq @on
        cpx #40
        bne @iq
        jmp VX80 + 3            ; (its RTS goes on to the next statement)
@on:    jmp VX80
@iq:    jmp IQERR
@nf:    ldx #ERR_NOVX80
        jmp ERROR
vx80sig: .byte $56, $58, $38, $30       ; "VX80"

; =======================================================================
; Keywords, in token order from $CC.  A keyword that starts another one
; comes after it (PALSAVE and PALFADE before PAL, VXON and VXOFF before VX).

.macro KW s
        .repeat .strlen(s) - 1, i
        .byte .strat(s, i)
        .endrepeat
        .byte .strat(s, .strlen(s) - 1) | $80
.endmacro

kwtab:  KW "VXON"               ; $CC
        KW "VXOFF"
        KW "VMODE"
        KW "VCTRL"
        KW "PRIO"               ; $D0
        KW "WIDE"
        KW "PALSAVE"
        KW "PALFADE"
        KW "PAL"
        KW "LAYER"
        KW "SCROLL"
        KW "TILE"
        KW "VCLS"               ; $D8
        KW "PLOT"
        KW "LINE"
        KW "BOX"
        KW "SPRITE"
        KW "SPROFF"
        KW "SPRGROUP"
        KW "VPOKE"
        KW "XPOKE"              ; $E0
        KW "BLIT"
        KW "BFILL"
        KW "VSYNC"
        KW "VLOAD"
        KW "VPEEK"              ; $E5 functions
        KW "XPEEK"
        KW "VX"
        KW "HIT"
        KW "VBUSY"
        KW "VTEXT"              ; $EA statement
        .byte 0

stmts:  .word vxon-1, vxoff-1, vmode-1, vctrl-1, prio-1, wide-1, palsave-1
        .word palfade-1, pal-1, layer-1, scroll-1, tile-1, vcls-1, plot-1
        .word line-1, box-1, sprite-1, sproff-1, sprgroup-1, vpoke-1
        .word xpoke-1, blit-1, bfill-1, vsync-1, vload-1
funcs:  .word vpeek-1, xpeek-1, vx-1, hit-1, vbusy-1
        .word vtext-1           ; (stmts' entry for $EA, after the functions)

; =======================================================================
; Variables (part of the image, so a host install starts them at 0)

.segment "WEDGELO"

vxflag: .byte 0                 ; set by VXON
hexmode: .byte 0
amin:   .byte 0
amax:   .byte 0
argc:   .byte 0
al:     .res 9
am:     .res 9
ah:     .res 9
tmp:    .res 4
pa:     .res 3
vaddr:  .res 3
desc:   .res 31
level:  .byte 0
cur:    .byte 0
last:   .byte 0
rgb:    .res 3
lnum:   .byte 0
lbuf:   .res 32
lbpp:   .byte 0
lshift: .byte 0
lwidth: .res 2
lstride: .res 2
dbpp:   .byte 0                 ; drawing layer: 0 = none
dshift: .byte 0
dw:     .res 2
dbase:  .res 3
dstride: .res 2
dlayer: .byte $FF
px:     .res 2
py:     .res 2
pc:     .byte 0
pos:    .byte 0
lx1:    .res 2                  ; lx1, ly1, lx2, ly2 in this order
ly1:    .res 2
lx2:    .res 2
ly2:    .res 2
ddx:    .res 2
ddy:    .res 2
lsx:    .res 2
lsy:    .res 2
lerr:   .res 2
le2:    .res 2
bsave:  .res 9
bw:     .res 2
bh:     .byte 0
snum:   .byte 0
spt:    .byte 0
sx:     .res 2
sy:     .res 2
sattr:  .res 2
vflags: .byte 0
veof:   .byte 0
verr:   .byte 0
