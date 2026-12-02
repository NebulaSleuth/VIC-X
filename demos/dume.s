; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; dume.s - Dume: a first-person engine for Doom-format maps, on VIC-X.
;
; An engine of its own, written for this machine, that plays a map of the
; free Freedoom game data (converted by ../tools/dume_conv.py; the WAD is
; not in this repository, see build.py).  It draws the way id Tech 1 does,
; front to back through the map's BSP tree, but every pixel is put down by
; VIC-X's DMA engine:
;
;   - the 6502 walks the BSP, culls subtrees by their bounding boxes, and
;     fetches each visible subsector's segs from XRAM with the REU;
;   - for each seg it works out, column by column, which rows are wall
;     (upper, lower or middle texture) and which are floor or ceiling;
;   - each piece of wall becomes a record for a scaled copy (a texture
;     column in XRAM, pre-shaded, to a column of the 160x200 8-bit bitmap
;     in VRAM, the step set by the distance), each floor or ceiling span a
;     record for a fill (spans in neighbouring columns that match are
;     merged into one rectangle);
;   - at the end of the frame two 2D DMA copies scatter the records into a
;     fill list and a piece list in VRAM, 32 bytes a descriptor, and two
;     DMA_CMD writes run them into the back buffer; the 6502 goes on to the
;     next frame meanwhile.
;
; The maths is 16- and 24-bit fixed point with log2/exp tables for products
; and quotients (VIC-X v1 has no maths unit) and exact quarter-square
; products where the error would show.  ../tools/dume_model.py is the
; same engine in Python: the blueprint, and the way to check this one.
;
; Joystick in port 2: up and down walk, left and right turn, fire with left
; or right steps sideways.  At start a fixed camera path is run three times,
; at 1 MHz and with the Ultimate's turbo at $D031 = $0F and $8F, and the
; timings are left at RESULTS for reading back (see notes/dume-issues.md).

.ifndef VICX_BLIT_FRACTION
VICX_BLIT_FRACTION = $40        ; CAP_BLIT bit 6: scaled copy start fractions at +28, +29
.endif
NEED_XRAM_MB = 2
NEED_FEAT    = VICX_FEAT_BITMAP | VICX_FEAT_BLITTER
CPU_TEXT     = $0400 + 0 * 40 + 32  ; top row, right
LD_IN        = $6000                ; the loader's buffers: inside the room of the
LD_OUT       = $8100                ; RAM image, which is copied in after loading
.include "demo.inc"
.include "assets.inc"
.include "dume_map.inc"

.assert DUME_DATA = 0, error, "the converter's XRAM addresses start at 0"
.assert log_hi = log_lo + $400, error, "log tables"
.assert exp_hi = exp_lo + $400, error, "exp tables"
.assert atan_hi = atan_lo + $400, error, "atan tables"
.assert sin_hi = sin_lo + $400, error, "sin tables"
.assert <sqr_lo = 0 && <sqr_hi = 0 && <sqm_lo = 0 && <sqm_hi = 0, error, "square tables"

; --- memory -------------------------------------------------------------------
BUF0    = $00000                ; three frame buffers in VRAM, 160 x 200; none
BUF1    = $07D00                ; crosses a 64 KB line, so a record's third
BUF2    = $10000                ; address byte is the buffer's
FLIST   = $17E00                ; fill descriptors (list in VRAM)
PLIST   = $1A800                ; scaled-copy descriptors
.assert PLIST + (MAXP + 1) * 32 <= $20000, error, "the lists run past VRAM"
MAXF    = 320                   ; fill records a frame
MAXP    = 448                   ; piece records a frame
PREC    = $4400                 ; piece records, 11 bytes: descriptor +2-+12
FREC    = PREC + MAXP * 11      ; fill records, 7 bytes: +6-+12
.assert FREC + MAXF * 7 <= $6000, error, "records run into the RAM image"
PSTEP   = $F700                 ; the pieces' Y steps and start fractions: +26-+28
FVAL    = PSTEP + MAXP * 3      ; the fills' values: +18
.assert MAP_RAM1_C64 + MAP_RAM1_LEN <= PSTEP, error, "the RAM image runs into the steps"
.assert FVAL + MAXF <= $FFF0, error, "records run into the vectors"
RESULTS = $CF00                 ; benchmark results, read back over REST
NEAR    = 64                    ; near plane: 4 map units, 12.4
SMIN    = 200                   ; scale limits (4.12 rows per map unit)
SMAX    = 65000
PATHN   = 64                    ; frames along the camera path

REU_CMD  = $DF01
REU_C64  = $DF02
REU_ADDR = $DF04
REU_LEN  = $DF07
REU_CTRL = $DF0A

; seg record fields (dume_conv.py)
SG_V1X = 0
SG_V1Y = 2
SG_V2X = 4
SG_V2Y = 6
SG_U   = 8
SG_LEN = 10
SG_FS  = 12
SG_BS  = 13
SG_TM  = 14
SG_TU  = 15
SG_TL  = 16
SG_FL  = 17
SG_TT0 = 18
SG_TT1 = 19
SG_TT2 = 20

; --- zero page -------------------------------------------------------------------
sqp1    = $02                   ; multiply: sqr_lo + a
sqp2    = $04                   ; sqr_hi + a
sqp3    = $06                   ; sqm_lo + ~a
sqp4    = $08                   ; sqm_hi + ~a
lgp     = $0A                   ; table pointer (low byte 0)
lv      = $0C                   ; lg input, 4 bytes
lr      = $10                   ; lg result, 2
ex      = $12                   ; exp input, 2 (signed)
er      = $14                   ; exp result, 4
t0      = $18                   ; scratch t0-t7
t1      = $19
t2      = $1A
t3      = $1B
t4      = $1C
t5      = $1D
t6      = $1E
t7      = $1F
ma      = $20                   ; 16x16 multiply: ma, mb -> mr (4)
mb      = $22
mr      = $24
msg     = $28                   ; sign of a product
px      = $29                   ; viewer x, y (map units), angle
py      = $2B
ang     = $2D
viewz   = $2F
cosv    = $31
sinv    = $33
lgcos   = $35
lgsin   = $37
csg     = $39                   ; $80: cos negative; bit 6: cos zero
ssg     = $3A
bgc     = $3B                   ; background ceiling and floor colours
bgf     = $3C
bufb    = $3D                   ; base of the buffer being drawn (16 bits)
frp     = $3F                   ; next fill record
fvp     = $41
nf      = $43                   ; fill records (16 bits)
prp     = $45                   ; next piece record
psp     = $47
np      = $49
node    = $4B
ssp     = $4D                   ; the seg record being drawn
nsolid  = $4F                   ; columns done
vx      = $50                   ; vertex in view space: X (3), Z (3)
vz      = $53
X1      = $56
Z1      = $59
X2      = $5C
Z2      = $5F
u1      = $62
u2      = $64
sx1     = $66                   ; screen x of the ends, 8.8 (3 bytes)
sx2     = $69
c1      = $6C
c2      = $6D
cc      = $6E                   ; the column
S1      = $6F
S2      = $71
US1     = $73                   ; 3 bytes
US2     = $76
dS      = $79                   ; 4 bytes, 16.16
dUS     = $7D                   ; 4 bytes, 24.8
Sacc    = $81
USacc   = $85
lgS     = $89
istep   = $8B
ucol    = $8D
shade   = $8F
lptr    = $90                   ; lighttab row of the seg's light
ylB     = $92                   ; rows, biased by one (0 = row -1)
yhB     = $93
ccB     = $94
fcB     = $95
midB    = $96
pk      = $97                   ; piece: which texture (0 mid, 1 upper, 2 lower)
py1     = $98                   ; piece rows
py2     = $99
fy1     = $9A                   ; fill rows
fn      = $9B
fcol    = $9C
fkind   = $9D
wside   = $9E
lgZ     = $9F
dvx     = $A1                   ; view transform: dx, dy and their logs
dvy     = $A3
lgdx    = $A5
lgdy    = $A7
sdx     = $A9                   ; sign/zero of dx, dy
sdy     = $AA
acc     = $AB                   ; 4-byte accumulator
pdx     = $AF                   ; point_angle: dx, dy; result
pdy     = $B1
pang    = $B3
tmp32   = $B5                   ; 4 bytes
stp     = $B9                   ; walk stack depth
rowR    = $C1                   ; row accumulators: top, bottom, high, low (16.16)
rowD    = $D1                   ; and their steps a column (to $E0)
lt2     = $BA                   ; lg's own scratch
lt3     = $BB
lt4     = $BC
lt5     = $BD
mt      = $BE                   ; the multiplies' own scratch (2)
xt      = $C0                   ; exp's own scratch

.code
main:
        lda #$35                        ; RAM under BASIC and KERNAL, I/O on
        sta $01
        lda #<nmi
        sta $FFFA
        lda #>nmi
        sta $FFFB
        lda VICX_CAP_BLIT               ; scaled copy and lists in VRAM?
        and #VICX_BLIT_SCALED | VICX_BLIT_LIST
        cmp #VICX_BLIT_SCALED | VICX_BLIT_LIST
        beq :+
        lda #$37
        sta $01
        ldx #<msg_noblit
        ldy #>msg_noblit
        jmp demo_fail
:       lda VICX_CAP_VRAM
        cmp #$10
        bcs :+
        lda #$37
        sta $01
        ldx #<msg_noblit
        ldy #>msg_noblit
        jmp demo_fail
:
        lda VICX_CAP_BLIT               ; start fractions: where the build has them
        and #VICX_BLIT_FRACTION
        beq :+
        lda #$FF
:       sta fracmask
        jsr setup
        jsr bench
        jmp play

nmi:    rti

msg_noblit:
        .byte "THIS DEMO NEEDS VIC-X WITH 128 KB VRAM,", 13
        .byte "THE SCALED COPY AND LISTS IN VRAM.", 0

; --- profiling (a build with -D DUME_PROF) ---------------------------------------
; PS n / PE n time a section with CIA 1 timer A into PROF + 4 n (32 bits);
; lg and exp calls and the columns walked are counted after them.
PROF    = $CE00
.macro PS n
.ifdef DUME_PROF
        php
        pha
        lda #2 * n
        jsr prof_start
        pla
        plp
.endif
.endmacro
.macro PE n
.ifdef DUME_PROF
        php
        pha
        lda #n
        jsr prof_end
        pla
        plp
.endif
.endmacro
.ifdef DUME_PROF
prof_start:                             ; A = 2 n: the timer now into PROF + $80 + A
        stx prof_x
        sty prof_y
        tay
:       ldx $DC05                       ; high, low, high again: no torn reads
        lda $DC04
        cpx $DC05
        bne :-
        sta PROF + $80,y
        txa
        sta PROF + $81,y
        ldx prof_x
        ldy prof_y
        rts
prof_end:                               ; A = n: add the time since its start to PROF + 4 n
        stx prof_x
        sty prof_y
        sta prof_n
:       ldx $DC05
        lda $DC04
        cpx $DC05
        bne :-
        sta PROF + $A2
        stx PROF + $A3
        lda prof_n
        asl
        tay                             ; 2 n
        sec
        lda PROF + $80,y
        sbc PROF + $A2
        sta PROF + $A0
        lda PROF + $81,y
        sbc PROF + $A3
        sta PROF + $A1
        tya
        asl
        tay                             ; 4 n
        clc
        lda PROF,y
        adc PROF + $A0
        sta PROF,y
        lda PROF + 1,y
        adc PROF + $A1
        sta PROF + 1,y
        lda PROF + 2,y
        adc #0
        sta PROF + 2,y
        lda PROF + 3,y
        adc #0
        sta PROF + 3,y
        ldx prof_x
        ldy prof_y
        rts
prof_x: .byte 0
prof_y: .byte 0
prof_n: .byte 0
.endif
.macro PCOUNT n
.ifdef DUME_PROF
        inc PROF + $40 + 2 * n
        bne *+5
        inc PROF + $41 + 2 * n
.endif
.endmacro

; --- set-up ---------------------------------------------------------------------
setup:
        ; the RAM image: tables and the map
        XRAM_TO_C64 MAP_RAM0_X, MAP_RAM0_C64, MAP_RAM0_LEN
        XRAM_TO_C64 MAP_RAM1_X, MAP_RAM1_C64, MAP_RAM1_LEN
        XRAM_TO_VRAM DUME_DATA, VICX_PALETTE, 1024
        lda #>sqr_lo
        sta sqp1 + 1
        lda #>sqr_hi
        sta sqp2 + 1
        lda #>sqm_lo
        sta sqp3 + 1
        lda #>sqm_hi
        sta sqp4 + 1
        lda #0
        sta lgp
        ldx #0                          ; row * 160
        lda #0
        sta t0
        sta t1
:       lda t0
        sta rowaddr_lo,x
        lda t1
        sta rowaddr_hi,x
        clc
        lda t0
        adc #160
        sta t0
        bcc :+
        inc t1
:       inx
        cpx #202
        bne :--
        ; the text screen: blank, white, the title on the top row
        ldx #0
:       lda #$20
        sta $0400,x
        sta $0500,x
        sta $0600,x
        sta $06E8,x
        lda #1
        sta $D800,x
        sta $D900,x
        sta $DA00,x
        sta $DAE8,x
        inx
        bne :-
        lda #0
        sta $D020
        sta $D021
        PRINT_AT 0, title
        lda #$1B                        ; text mode, 25 rows
        sta $D011
        lda #$15
        sta $D018
        ; the frame buffers black
        DMA_DESC 0, VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, BUF0, 64000, 0, 0, 0, 0, 0, VICX_DMA_NONE
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        DMA_DESC 0, VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, BUF2, 32000, 0, 0, 0, 0, 0, VICX_DMA_NONE
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        ; every list slot: a template copied in by one 2D DMA (source stride 0)
        DMA_DESC 0, VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM | VICX_DMA_2D, ftempl, FLIST, 32, MAXF + 1, 0, 32, 0, 0, VICX_DMA_NONE
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        DMA_DESC 0, VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM | VICX_DMA_2D, ptempl, PLIST, 32, MAXP + 1, 0, 32, 0, 0, VICX_DMA_NONE
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        lda #0
        sta oldnf
        sta oldnf + 1
        sta oldnp
        sta oldnp + 1
        ; the scatter: four chained descriptors, C64 RAM to the lists
        DMA_DESC 0, VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM | VICX_DMA_2D, FREC, FLIST + 6, 7, 0, 7, 32, 0, 0, 1
        DMA_DESC 1, VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM | VICX_DMA_2D, FVAL, FLIST + 18, 1, 0, 1, 32, 0, 0, 2
        DMA_DESC 2, VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM | VICX_DMA_2D, PREC, PLIST + 2, 11, 0, 11, 32, 0, 0, 3
        DMA_DESC 3, VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM | VICX_DMA_2D, PSTEP, PLIST + 26, 3, 0, 3, 32, 0, 0, VICX_DMA_NONE
        ; layer 0: 8-bit bitmap, double-width pixels, 160 bytes a line
        LAYER_SET VICX_LAYER0, VICX_LMODE_BITMAP8 | VICX_LMODE_DOUBLE, 0, BUF0, 0, 0, 0, 160, 0
        lda #VICX_CTRL_L0 | VICX_CTRL_BGTRANS
        sta VICX_CTRL
        lda #0
        sta buf
        sta pend
        sta pendok
        sta prevok
        lda #$FF                        ; nothing drawn on show yet
        sta dispbuf
        ; the flip: at the start of each frame VIC-X raises IRQ_STAT bit 2;
        ; the handler shows the buffer waiting to be shown (port 1 only)
        lda #<irq
        sta $FFFE
        lda #>irq
        sta $FFFF
        lda #$07
        sta VICX_IRQ_STAT
        lda #VICX_IRQ_FRAME
        sta VICX_IRQ_EN
        cli
        ; CIA 1 timers A and B as one 32-bit down counter of microseconds
        lda #$FF
        sta $DC04
        sta $DC05
        sta $DC06
        sta $DC07
        lda #%01010001                  ; B: count A's underflows, load, start
        sta $DC0F
        lda #%00010001                  ; A: phi2, continuous, load, start
        sta $DC0E
        ; the viewer
        lda #<MAP_START_X
        sta px
        lda #>MAP_START_X
        sta px + 1
        lda #<MAP_START_Y
        sta py
        lda #>MAP_START_Y
        sta py + 1
        lda #<MAP_START_ANG
        sta ang
        lda #>MAP_START_ANG
        sta ang + 1
        lda #0
        sta pxf
        sta pyf
        jsr cell_here
        lda cellv
        cmp #$FF
        bne :+
        lda #0
:       sta vsec
        rts

title:  .byte "DUME  ", 0

; list slot templates: everything but what the scatter writes
ftempl: .byte VICX_DMA_FILL, VICX_DMA_DST_VRAM | VICX_DMA_2D
        .dword 0, 0
        .word 1, 0, 0, 160
        .byte 0, 0, VICX_DMA_NONE, 0, 0, 0
        .word $0100, $0100
        .byte 0, 0, 0, 0
ptempl: .byte VICX_DMA_SCALED, VICX_DMA_SRC_XRAM | VICX_DMA_DST_VRAM | VICX_DMA_2D
        .dword 0, 0
        .word 1, 0, 1, 160
        .byte 0, MAP_TRANS, VICX_DMA_NONE, 0, 0, 0
        .word $0100, $0100
        .byte 0, 0, 0, 0

; --- the frame ---------------------------------------------------------------------
; One frame: draw it (records), let the last frame's lists finish, show
; that frame, start this one's.  Times each part into the current pass.
frame:
        jsr tnow
        jsr render
        ldx #R_TREND
        jsr tadd
        jsr dma_drain
        ldx #R_TDRAIN
        jsr tadd
        jsr flip
        ldx #R_TFLIP
        jsr tadd
        jsr kick
        ldx #R_TKICK
        jsr tadd
        jsr cpu_end
        ; counters
        lda nf
        sta t0
        lda nf + 1
        sta t1
        ldx #R_NF
        jsr radd16b
        lda np
        sta t0
        lda np + 1
        sta t1
        ldx #R_NP
        jsr radd16b
        rts

; Let the lists run to the end (starting the piece list when the fill list
; is done).
dma_drain:
:       jsr poll_dma
        lda pend
        bne :-
:       lda VICX_DMA_CMD
        bmi :-
        rts

; Start the piece list once the fill list has finished.
poll_dma:
        jsr vf_count                    ; (often, so the 8-bit counter cannot wrap unseen)
        lda pend
        beq @out
        lda VICX_DMA_CMD
        bmi @out
        VICX_P0_SET VICX_DMALIST, VICX_STEP_1
        lda #<PLIST
        sta VICX_P0_DATA
        lda #>PLIST
        sta VICX_P0_DATA
        lda #^PLIST
        sta VICX_P0_DATA
        lda #VICX_DMA_LIST
        sta VICX_DMA_CMD
        lda #0
        sta pend
@out:   rts

; The last frame's lists have finished: its buffer is shown at the start of
; the next frame (irq).  This frame's buffer must not be the one on show
; (only possible when two frames finish within one): then wait for the IRQ.
flip:
        lda prevok
        beq @wait
        sei
        lda prevbuf
        sta pendbuf
        lda #1
        sta pendok
        cli
@wait:  lda dispbuf
        cmp buf
        beq @wait
        lda buf
        sta prevbuf
        lda #1
        sta prevok
        rts

; Start of a frame: show the buffer waiting to be shown.
irq:    pha
        lda VICX_IRQ_STAT
        and #VICX_IRQ_FRAME
        beq @out
        sta VICX_IRQ_STAT               ; (1 clears)
        lda pendok
        beq @out
        txa
        pha
        ldx pendbuf
        stx dispbuf
        lda #<(VICX_LAYER0 + VICX_L_BASE)
        sta VICX_P1_ADDRL
        lda #>(VICX_LAYER0 + VICX_L_BASE)
        sta VICX_P1_ADDRM
        lda #((VICX_LAYER0 + VICX_L_BASE) >> 16) | VICX_STEP_1
        sta VICX_P1_ADDRH
        lda bufs_lo,x
        sta VICX_P1_DATA
        lda bufs_hi,x
        sta VICX_P1_DATA
        lda bufs_b2,x
        sta VICX_P1_DATA
        lda #0
        sta pendok
        pla
        tax
@out:   pla
        rti

bufs_lo: .byte <BUF0, <BUF1, <BUF2
bufs_hi: .byte >BUF0, >BUF1, >BUF2
bufs_b2: .byte ^BUF0, ^BUF1, ^BUF2

; Scatter this frame's records into the lists and start the fill list.
kick:
        ; the old ends back to their operations, the new ends $FF
        lda oldnf
        ldx oldnf + 1
        ldy #VICX_DMA_FILL
        jsr fend
        lda oldnp
        ldx oldnp + 1
        ldy #VICX_DMA_SCALED
        jsr pend_set
        lda nf
        sta oldnf
        ldx nf + 1
        stx oldnf + 1
        ldy #$FF
        jsr fend
        lda np
        sta oldnp
        ldx np + 1
        stx oldnp + 1
        ldy #$FF
        jsr pend_set
        ; the heights of the four scatter descriptors
        VICX_P0_SET VICX_DMADESC + 0 * 32 + VICX_D_HEIGHT, VICX_STEP_1
        lda nf
        sta VICX_P0_DATA
        lda nf + 1
        sta VICX_P0_DATA
        VICX_P0_SET VICX_DMADESC + 1 * 32 + VICX_D_HEIGHT, VICX_STEP_1
        lda nf
        sta VICX_P0_DATA
        lda nf + 1
        sta VICX_P0_DATA
        VICX_P0_SET VICX_DMADESC + 2 * 32 + VICX_D_HEIGHT, VICX_STEP_1
        lda np
        sta VICX_P0_DATA
        lda np + 1
        sta VICX_P0_DATA
        VICX_P0_SET VICX_DMADESC + 3 * 32 + VICX_D_HEIGHT, VICX_STEP_1
        lda np
        sta VICX_P0_DATA
        lda np + 1
        sta VICX_P0_DATA
        lda #0
        sta VICX_DMA_CMD                ; the CPU stops while it reads C64 RAM
:       lda VICX_DMA_CMD
        bmi :-
        VICX_P0_SET VICX_DMALIST, VICX_STEP_1
        lda #<FLIST
        sta VICX_P0_DATA
        lda #>FLIST
        sta VICX_P0_DATA
        lda #^FLIST
        sta VICX_P0_DATA
        lda #VICX_DMA_LIST
        sta VICX_DMA_CMD
        lda #1
        sta pend
        ldx buf                         ; the next frame draws the next buffer
        inx
        cpx #3
        bcc :+
        ldx #0
:       stx buf
        rts

; Write Y as the operation of fill slot X:A / piece slot X:A.
fend:   sty t2
        sta t0
        stx t1
        lda #<FLIST
        ldx #>FLIST
        ldy #^FLIST
        jmp slot_op
pend_set:
        sty t2
        sta t0
        stx t1
        lda #<PLIST
        ldx #>PLIST
        ldy #^PLIST
slot_op:                                ; port 0 = list + slot * 32, write t2
        sta t3
        stx t4
        sty t5
        lda t0                          ; slot * 32 (slot < 2048)
        sta t6
        lda t1
        ldx #5
:       asl t6
        rol a
        dex
        bne :-
        sta t7
        clc
        lda t6
        adc t3
        sta VICX_P0_ADDRL
        lda t7
        adc t4
        sta VICX_P0_ADDRM
        lda t5
        adc #0
        ora #VICX_STEP_1
        sta VICX_P0_ADDRH
        lda t2
        sta VICX_P0_DATA
        rts

; --- drawing a frame ------------------------------------------------------------
render:
        ; sine and cosine of the angle (1024 steps)
        lda ang + 1
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        sta t0                          ; index bits 8-9
        lda ang
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        sta t1
        lda ang + 1
        asl
        asl
        ora t1
        sta t2                          ; index bits 0-7
        clc
        lda t0
        adc #>sin_lo
        sta lgp + 1
        ldy t2
        lda (lgp),y
        sta sinv
        lda lgp + 1
        adc #4
        sta lgp + 1
        lda (lgp),y
        sta sinv + 1
        lda t0                          ; cos = sin(a + 256)
        clc
        adc #1
        and #3
        adc #>sin_lo
        sta lgp + 1
        lda (lgp),y
        sta cosv
        lda lgp + 1
        clc
        adc #4
        sta lgp + 1
        lda (lgp),y
        sta cosv + 1
        ldx #cosv
        jsr lg_signed16
        lda lr
        sta lgcos
        lda lr + 1
        sta lgcos + 1
        stx csg
        ldx #sinv
        jsr lg_signed16
        lda lr
        sta lgsin
        lda lr + 1
        sta lgsin + 1
        stx ssg
        ; the eye and the background, from the viewer's sector
        ldx vsec
        clc
        lda fl_lo,x
        adc #VIEWZ_EYE
        sta viewz
        lda fl_hi,x
        adc #0
        sta viewz + 1
        lda sec_ccol,x
        sta bgc
        lda sec_fcol,x
        sta bgf
        ldx buf
        lda bufs_lo,x
        sta bufb
        lda bufs_hi,x
        sta bufb + 1
        lda bufs_b2,x
        sta bufb2
        ; clip arrays: nothing drawn yet
        ldx #159
:       lda #0
        sta ccbuf,x
        sta solid,x
        lda #201
        sta fcbuf,x
        dex
        cpx #$FF
        bne :-
        lda #0
        sta vcok                        ; the viewer has moved: no cached vertex
        sta nsolid
        sta nf
        sta nf + 1
        sta np
        sta np + 1
        sta stp
        lda #<FREC
        sta frp
        lda #>FREC
        sta frp + 1
        lda #<FVAL
        sta fvp
        lda #>FVAL
        sta fvp + 1
        lda #<PREC
        sta prp
        lda #>PREC
        sta prp + 1
        lda #<PSTEP
        sta psp
        lda #>PSTEP
        sta psp + 1
        ; the background: two fills, ceiling colour over the top half
        lda #0
        sta fy1
        lda #100
        sta fn
        lda bgc
        sta fcol
        jsr new_fill_wide
        lda #100
        sta fy1
        lda bgf
        sta fcol
        jsr new_fill_wide
        lda #<MAP_ROOT
        sta node
        lda #>MAP_ROOT
        sta node + 1
        jmp walk

; A 160-wide fill of fn rows from row fy1, colour fcol.
new_fill_wide:
        lda #0
        sta cc
        jsr new_fill
        ldy #4
        lda #160
        sta (frp),y
        jmp fill_next

; --- the BSP ----------------------------------------------------------------------
; Front to back from `node': the side the viewer is on, then the other side
; if its bounding box is in view and not hidden.
walk:
        jsr poll_dma
        inc st_nodes
        bne :+
        inc st_nodes + 1
:       PS 0
        jsr node_side                   ; A = 0 or 1
        PE 0
        ldx stp
        sta wstk_s,x
        lda node
        sta wstk_l,x
        lda node + 1
        sta wstk_h,x
        inc stp
        lda wstk_s,x
        jsr walk_child
        dec stp
        lda nsolid
        cmp #160
        beq @ret
        ldx stp
        lda wstk_l,x
        sta node
        lda wstk_h,x
        sta node + 1
        lda wstk_s,x
        eor #1
        sta wside
        PS 1
        jsr bbox_vis
        PE 1
        bcc @ret
        lda wside
        jmp walk_child
@ret:   rts

; Child A (0 right, 1 left) of `node': a node (walked) or a subsector.
walk_child:
        clc
        adc #12
        tay
        lda (node),y                    ; its seg count (0: a node)
        sta t7
        tya
        sec
        sbc #12
        asl
        adc #8
        tay
        lda (node),y
        tax
        iny
        lda (node),y
        stx node
        sta node + 1
        lda t7
        bne subsector
        jmp walk

; Fetch subsector (node * 8 in XRAM, t7 segs) with the REU and draw its segs.
subsector:
        inc st_ssecs
        bne :+
        inc st_ssecs + 1
:
        lda #<ssbuf
        sta REU_C64
        lda #>ssbuf
        sta REU_C64 + 1
        lda node                        ; address = node * 8
        sta t0
        lda node + 1
        sta t1
        lda #0
        sta t2
        ldx #3
:       asl t0
        rol t1
        rol t2
        dex
        bne :-
        lda t0
        sta REU_ADDR
        lda t1
        sta REU_ADDR + 1
        lda t2
        sta REU_ADDR + 2
        lda t7                          ; length = 2 + 24 * segs
        sta t3
        lda #0
        sta t4
        ldx #3                          ; * 8
:       asl t3
        rol t4
        dex
        bne :-
        lda t3                          ; * 3
        asl
        sta t5
        lda t4
        rol a
        sta t6
        clc
        lda t5
        adc t3
        sta t5
        lda t6
        adc t4
        sta t6
        clc
        lda t5
        adc #2
        sta REU_LEN
        lda t6
        adc #0
        sta REU_LEN + 1
        lda #0
        sta REU_CTRL
        lda #$91                        ; REU to C64, now
        PS 2
        sta REU_CMD
        PE 2
        lda #<(ssbuf + 2)
        sta ssp
        lda #>(ssbuf + 2)
        sta ssp + 1
        lda t7
        sta segleft
@seg:   PS 3
        jsr seg
        PE 3
        lda nsolid
        cmp #160
        beq @done
        clc
        lda ssp
        adc #24
        sta ssp
        bcc :+
        inc ssp + 1
:       dec segleft
        bne @seg
@done:  rts

; Which side of node's partition line the viewer is on: A = 0 (right) or 1.
node_side:
        ldy #4                          ; dx
        lda (node),y
        iny
        ora (node),y
        bne @dx
        ; dx = 0: x <= nx ? dy > 0 : dy < 0
        ldy #0
        sec
        lda (node),y
        sbc px
        iny
        lda (node),y
        sbc px + 1
        bvc :+
        eor #$80
:       ; N set: nx < px
        bmi @xgt
        ldy #7                          ; x <= nx: dy > 0
        lda (node),y
        bmi @e0
        dey
        ora (node),y
        beq @e0
        bne @e1
@xgt:   ldy #7                          ; dy < 0
        lda (node),y
        bmi @e1
@e0:    lda #0
        rts
@e1:    lda #1
        rts
@dx:    ldy #6                          ; dy
        lda (node),y
        iny
        ora (node),y
        bne @gen
        ; dy = 0: y <= ny ? dx < 0 : dx > 0
        ldy #2
        sec
        lda (node),y
        sbc py
        iny
        lda (node),y
        sbc py + 1
        bvc :+
        eor #$80
:       bmi @ygt
        ldy #5                          ; dx < 0
        lda (node),y
        bmi @r1
        bpl @r0
@ygt:   ldy #5                          ; dx > 0
        lda (node),y
        bmi @r0
        dey
        ora (node),y
        beq @r0
        bne @r1
@gen:   ; left = dy * (x - nx), right = (y - ny) * dx; 0 if right < left
        ldy #6
        lda (node),y
        sta ma
        iny
        lda (node),y
        sta ma + 1
        ldy #0
        sec
        lda px
        sbc (node),y
        sta mb
        iny
        lda px + 1
        sbc (node),y
        sta mb + 1
        jsr smul16
        ldx #3
:       lda mr,x
        sta tmp32,x
        dex
        bpl :-
        ldy #2
        sec
        lda py
        sbc (node),y
        sta ma
        iny
        lda py + 1
        sbc (node),y
        sta ma + 1
        ldy #4
        lda (node),y
        sta mb
        iny
        lda (node),y
        sta mb + 1
        jsr smul16                      ; mr = right
        ; right < left?
        sec
        lda mr
        sbc tmp32
        lda mr + 1
        sbc tmp32 + 1
        lda mr + 2
        sbc tmp32 + 2
        lda mr + 3
        sbc tmp32 + 3
        bvc :+
        eor #$80
:       bmi @r0
@r1:    lda #1
        rts
@r0:    lda #0
        rts

; Is the bounding box of child `wside' of `node' in view and not all hidden?
; Carry set: yes.  (The id Tech 1 test: the box's two silhouette corners as
; angles from the viewer, clipped to the view, as columns.)
bbox_vis:
        inc st_bbox
        bne :+
        inc st_bbox + 1
:       lda wside
        asl
        asl
        clc
        adc #14
        tay
        ldx #0
:       lda (node),y                    ; top, bottom, left, right, in map units
        sta t0
        lda #0
        .repeat MAP_BBSHIFT
        asl t0
        rol a
        .endrepeat
        sta t1
        clc
        lda t0
        adc bborg_lo,x
        sta bbx_lo,x
        lda t1
        adc bborg_hi,x
        sta bbx_hi,x
        iny
        inx
        cpx #4
        bne :-
        ; boxx: 0 px <= left, 1 px < right, 2
        ldx #0
        lda bbx_lo + 2                  ; left - px >= 0 ?
        sec
        sbc px
        lda bbx_hi + 2
        sbc px + 1
        bvc :+
        eor #$80
:       bpl @bx
        inx
        lda px                          ; px - right < 0 ?
        sec
        sbc bbx_lo + 3
        lda px + 1
        sbc bbx_hi + 3
        bvc :+
        eor #$80
:       bmi @bx
        inx
@bx:    stx t2
        ldx #0
        lda py                          ; py - top >= 0 ?
        sec
        sbc bbx_lo + 0
        lda py + 1
        sbc bbx_hi + 0
        bvc :+
        eor #$80
:       bpl @by
        inx
        lda bbx_lo + 1                  ; bottom - py < 0 ?
        sec
        sbc py
        lda bbx_hi + 1
        sbc py + 1
        bvc :+
        eor #$80
:       bmi @by
        inx
@by:    txa
        asl
        asl
        ora t2
        cmp #5
        bne :+
        sec                             ; the viewer is inside
        rts
:       asl
        asl
        tax                             ; checkcoord[pos] * 4
        lda checkcoord,x
        tay
        lda bbx_lo,y
        sec
        sbc px
        sta pdx
        lda bbx_hi,y
        sbc px + 1
        sta pdx + 1
        lda checkcoord + 1,x
        tay
        lda bbx_lo,y
        sec
        sbc py
        sta pdy
        lda bbx_hi,y
        sbc py + 1
        sta pdy + 1
        stx bbidx
        jsr point_angle
        sec
        lda pang
        sbc ang
        sta bba1
        lda pang + 1
        sbc ang + 1
        sta bba1 + 1
        ldx bbidx
        lda checkcoord + 2,x
        tay
        lda bbx_lo,y
        sec
        sbc px
        sta pdx
        lda bbx_hi,y
        sbc px + 1
        sta pdx + 1
        lda checkcoord + 3,x
        tay
        lda bbx_lo,y
        sec
        sbc py
        sta pdy
        lda bbx_hi,y
        sbc py + 1
        sta pdy + 1
        jsr point_angle
        sec
        lda pang
        sbc ang
        sta bba2
        lda pang + 1
        sbc ang + 1
        sta bba2 + 1
        ; span = a1 - a2; >= 180 degrees: the viewer is in it
        sec
        lda bba1
        sbc bba2
        sta bbsp
        lda bba1 + 1
        sbc bba2 + 1
        sta bbsp + 1
        bpl :+
        sec
        rts
:       ; t = a1 + clip; if t > 2 clip: t -= 2 clip; t >= span: hidden; a1 = clip
        clc
        lda bba1
        adc #<CLIPA
        sta t0
        lda bba1 + 1
        adc #>CLIPA
        sta t1
        lda #<(2 * CLIPA)
        cmp t0
        lda #>(2 * CLIPA)
        sbc t1
        bcs @a1ok                       ; 2 clip >= t
        sec
        lda t0
        sbc #<(2 * CLIPA)
        sta t0
        lda t1
        sbc #>(2 * CLIPA)
        sta t1
        lda t0
        cmp bbsp
        lda t1
        sbc bbsp + 1
        bcc :+
        jmp @hid
:       lda #<CLIPA
        sta bba1
        lda #>CLIPA
        sta bba1 + 1
@a1ok:  sec                             ; t = clip - a2
        lda #<CLIPA
        sbc bba2
        sta t0
        lda #>CLIPA
        sbc bba2 + 1
        sta t1
        lda #<(2 * CLIPA)
        cmp t0
        lda #>(2 * CLIPA)
        sbc t1
        bcs @a2ok
        sec
        lda t0
        sbc #<(2 * CLIPA)
        sta t0
        lda t1
        sbc #>(2 * CLIPA)
        sta t1
        lda t0
        cmp bbsp
        lda t1
        sbc bbsp + 1
        bcs @hid
        lda #<(-CLIPA)
        sta bba2
        lda #>(-CLIPA)
        sta bba2 + 1
@a2ok:  ; columns: vatox[(a + clip) >> 5]
        clc
        lda bba1
        adc #<CLIPA
        sta t0
        lda bba1 + 1
        adc #>CLIPA
        jsr vatox_a
        sta t2                          ; x1
        clc
        lda bba2
        adc #<CLIPA
        sta t0
        lda bba2 + 1
        adc #>CLIPA
        jsr vatox_a
        sta t3                          ; x2
        ldx t2                          ; a column's grace each side
        beq :+
        dex
:       lda t3
        cmp #160
        bcc :+
        lda #159
        sta t3
:       cpx t3
        beq :+
        bcs @hid
:
@scan:  lda solid,x
        beq @vis
        cpx t3
        beq @hid
        inx
        bne @scan
@hid:   inc st_bbfail
        clc
        rts
@vis:   sec
        rts

; vatox[(A:t0) >> 5], A:t0 in 0-$4000
vatox_a:
        sta t1
        lda t0
        lsr t1                          ; >> 5
        ror a
        lsr t1
        ror a
        lsr t1
        ror a
        lsr t1
        ror a
        lsr t1
        ror a
        tay
        lda t1
        beq @p0
        cmp #1
        beq @p1
        lda vatox + 512
        rts
@p1:    lda vatox + 256,y
        rts
@p0:    lda vatox,y
        rts

CLIPA = $2000
checkcoord:                             ; box corner indices (0 top, 1 bottom, 2 left, 3 right)
        .byte 3, 0, 2, 1,  3, 0, 2, 0,  3, 1, 2, 0,  0, 0, 0, 0
        .byte 2, 0, 2, 1,  0, 0, 0, 0,  3, 1, 3, 0,  0, 0, 0, 0
        .byte 2, 0, 3, 1,  2, 1, 3, 1,  2, 1, 3, 0
bborg_lo: .byte <MAP_ORG_Y, <MAP_ORG_Y, <MAP_ORG_X, <MAP_ORG_X
bborg_hi: .byte >MAP_ORG_Y, >MAP_ORG_Y, >MAP_ORG_X, >MAP_ORG_X

; --- a seg -------------------------------------------------------------------------
seg:
        inc st_segs
        bne :+
        inc st_segs + 1
:       ; the back, or edge on?  (v2x - v1x) * (py - v1y) >= (v2y - v1y) * (px - v1x)
        ldy #SG_V2X
        sec
        lda (ssp),y
        ldy #SG_V1X
        sbc (ssp),y
        sta ma
        ldy #SG_V2X + 1
        lda (ssp),y
        ldy #SG_V1X + 1
        sbc (ssp),y
        sta ma + 1
        ldy #SG_V1Y
        sec
        lda py
        sbc (ssp),y
        sta mb
        iny
        lda py + 1
        sbc (ssp),y
        sta mb + 1
        jsr smul16
        ldx #3
:       lda mr,x
        sta tmp32,x
        dex
        bpl :-
        ldy #SG_V2Y
        sec
        lda (ssp),y
        ldy #SG_V1Y
        sbc (ssp),y
        sta ma
        ldy #SG_V2Y + 1
        lda (ssp),y
        ldy #SG_V1Y + 1
        sbc (ssp),y
        sta ma + 1
        ldy #SG_V1X
        sec
        lda px
        sbc (ssp),y
        sta mb
        iny
        lda px + 1
        sbc (ssp),y
        sta mb + 1
        jsr smul16
        sec                             ; tmp32 - mr >= 0: not facing
        lda tmp32
        sbc mr
        lda tmp32 + 1
        sbc mr + 1
        lda tmp32 + 2
        sbc mr + 2
        lda tmp32 + 3
        sbc mr + 3
        bvc :+
        eor #$80
:       bmi :+
        rts
:       ; both ends in view space
        ldy #SG_V1X
        jsr vertex_c
        ldx #5
:       lda vx,x
        sta X1,x
        dex
        bpl :-
        ldy #SG_V2X
        jsr vertex_c
        ldx #5
:       lda vx,x
        sta X2,x
        dex
        bpl :-
        ; both behind the near plane?
        ldx #Z1
        jsr z_near
        bcs :+
        ldx #Z2
        jsr z_near
        bcs :+
        rts
:       ; sectors; a two-sided line that changes nothing is not drawn
        ldy #SG_FS
        lda (ssp),y
        sta fsec
        iny
        lda (ssp),y
        sta bsec
        cmp #$FF
        beq @tex
        tax
        ldy fsec
        lda ce_lo,x
        cmp ce_lo,y
        bne @tex
        lda ce_hi,x
        cmp ce_hi,y
        bne @tex
        lda fl_lo,x
        cmp fl_lo,y
        bne @tex
        lda fl_hi,x
        cmp fl_hi,y
        bne @tex
        lda sec_ccol,x
        cmp sec_ccol,y
        bne @tex
        lda sec_fcol,x
        cmp sec_fcol,y
        bne @tex
        rts
@tex:   ; u at each end: u1 = texture x & (full width - 1), u2 = u1 + length
        ldy #SG_TM
        lda (ssp),y
        bne :+
        iny
        lda (ssp),y
        bne :+
        iny
        lda (ssp),y
:       tax
        lda tx_wmask,x                  ; full width - 1 = 2 * wmask + 1
        sec
        rol a
        ldy #SG_U
        and (ssp),y
        sta u1
        lda #0
        sta u1 + 1
        txa
        bne :+
        sta u1                          ; no texture: 0
:       ldy #SG_LEN
        clc
        lda u1
        adc (ssp),y
        sta u2
        iny
        lda u1 + 1
        adc (ssp),y
        sta u2 + 1
        ; near clip
        ldx #Z1
        jsr z_near
        bcs :+
        jsr clip_v1
        jmp @proj
:       ldx #Z2
        jsr z_near
        bcs @proj
        jsr clip_v2
@proj:  ; screen x of each end, and the scale there
        ldx #X1
        jsr project                     ; -> t0-t2, lgZ
        lda t0
        sta sx1
        lda t1
        sta sx1 + 1
        lda t2
        sta sx1 + 2
        jsr scale_z
        sta S1 + 1
        stx S1
        ldx #X2
        jsr project
        lda t0
        sta sx2
        lda t1
        sta sx2 + 1
        lda t2
        sta sx2 + 2
        jsr scale_z
        sta S2 + 1
        stx S2
        ; sx1 >= sx2: nothing
        sec
        lda sx1
        sbc sx2
        lda sx1 + 1
        sbc sx2 + 1
        lda sx1 + 2
        sbc sx2 + 2
        bvc :+
        eor #$80
:       bmi :+
        rts
:       ; first and last column whose centre is in [sx1, sx2)
        clc
        lda sx1
        adc #127
        lda sx1 + 1
        adc #0
        sta t0
        lda sx1 + 2
        adc #0
        bmi @c1z                        ; before column 0
        bne @off                        ; past the right edge
        lda t0
        cmp #160
        bcs @off
        bcc @c1s
@c1z:   lda #0
@c1s:   sta c1
        clc
        lda sx2
        adc #127
        lda sx2 + 1
        adc #0
        sta t0
        lda sx2 + 2
        adc #0
        bmi @off
        bne @c2m
        lda t0
        beq @off                        ; column -1
        cmp #161
        bcs @c2m
        sec
        sbc #1
        bcs @c2s
@c2m:   lda #159
@c2s:   sta c2
        cmp c1
        bcs :+
@off:   rts
:
        ; u * S at each end
        lda u1
        ldx u1 + 1
        ldy #S1
        jsr uscale
        lda er
        sta US1
        lda er + 1
        sta US1 + 1
        lda er + 2
        sta US1 + 2
        lda u2
        ldx u2 + 1
        ldy #S2
        jsr uscale
        lda er
        sta US2
        lda er + 1
        sta US2 + 1
        lda er + 2
        sta US2 + 2
        jsr steps                       ; dS, dUS, Sacc, USacc
        inc st_drawn
        bne :+
        inc st_drawn + 1
:       jsr seg_prep
        jsr rows_init
        ; the columns
        PS 4
        lda c1
        sta cc
@col:   ldx cc
        PCOUNT 2
        lda solid,x
        bne @next
        PS 5
        jsr column
        PE 5
@next:  clc
        lda Sacc
        adc dS
        sta Sacc
        lda Sacc + 1
        adc dS + 1
        sta Sacc + 1
        lda Sacc + 2
        adc dS + 2
        sta Sacc + 2
        lda Sacc + 3
        adc dS + 3
        sta Sacc + 3
        clc
        lda USacc
        adc dUS
        sta USacc
        lda USacc + 1
        adc dUS + 1
        sta USacc + 1
        lda USacc + 2
        adc dUS + 2
        sta USacc + 2
        lda USacc + 3
        adc dUS + 3
        sta USacc + 3
        ; and the rows
        clc
        lda rowR + 0
        adc rowD + 0
        sta rowR + 0
        lda rowR + 1
        adc rowD + 1
        sta rowR + 1
        lda rowR + 2
        adc rowD + 2
        sta rowR + 2
        lda rowR + 3
        adc rowD + 3
        sta rowR + 3
        clc
        lda rowR + 4
        adc rowD + 4
        sta rowR + 4
        lda rowR + 5
        adc rowD + 5
        sta rowR + 5
        lda rowR + 6
        adc rowD + 6
        sta rowR + 6
        lda rowR + 7
        adc rowD + 7
        sta rowR + 7
        lda nrb                         ; one-sided: two heights
        cmp #16
        bne @rdone
        clc
        lda rowR + 8
        adc rowD + 8
        sta rowR + 8
        lda rowR + 9
        adc rowD + 9
        sta rowR + 9
        lda rowR + 10
        adc rowD + 10
        sta rowR + 10
        lda rowR + 11
        adc rowD + 11
        sta rowR + 11
        clc
        lda rowR + 12
        adc rowD + 12
        sta rowR + 12
        lda rowR + 13
        adc rowD + 13
        sta rowR + 13
        lda rowR + 14
        adc rowD + 14
        sta rowR + 14
        lda rowR + 15
        adc rowD + 15
        sta rowR + 15
@rdone:
        lda cc
        cmp c2
        beq @end
        inc cc
        jmp @col
@end:   PE 4
        lda closed                      ; a solid wall hides what is behind
        beq @out
        ldx c1
:       lda solid,x
        bne :+
        inc solid,x
        inc nsolid
:       cpx c2
        beq @out
        inx
        bne :--
@out:   rts

; Carry clear when the Z (3 bytes at X) is in front of the near plane... no:
; carry set when Z >= NEAR.
z_near: lda 2,x
        bmi @no
        bne @yes
        lda 1,x
        bne @yes
        lda 0,x
        cmp #NEAR
        rts
@no:    clc
        rts
@yes:   sec
        rts

; view_vertex through a one-entry cache: a seg's second end is usually the
; next seg's first.
vertex_c:
        lda vcok
        beq @new
        sty t6
        ldx #0
:       lda (ssp),y
        cmp vcxy,x
        bne @miss
        iny
        inx
        cpx #4
        bne :-
        ldx #5
:       lda vcv,x
        sta vx,x
        dex
        bpl :-
        rts
@miss:  ldy t6
@new:   sty t6
        jsr view_vertex
        ldy t6
        ldx #0
:       lda (ssp),y
        sta vcxy,x
        iny
        inx
        cpx #4
        bne :-
        ldx #5
:       lda vx,x
        sta vcv,x
        dex
        bpl :-
        lda #1
        sta vcok
        rts

; The seg record's vertex at Y (x, then y) into view space: vx (X), vz (Z),
; 24-bit signed, 12.4.  X = dx sin - dy cos, Z = dx cos + dy sin.
.ifdef DUME_PROF
view_vertex: PS 10
        jsr view_vertex_i
        PE 10
        rts
view_vertex_i:
.else
view_vertex:
.endif
        sec
        lda (ssp),y
        sbc px
        sta dvx
        iny
        lda (ssp),y
        sbc px + 1
        sta dvx + 1
        iny
        sec
        lda (ssp),y
        sbc py
        sta dvy
        iny
        lda (ssp),y
        sbc py + 1
        sta dvy + 1
        ldx #dvx
        jsr lg_signed16
        lda lr
        sta lgdx
        lda lr + 1
        sta lgdx + 1
        stx sdx
        ldx #dvy
        jsr lg_signed16
        lda lr
        sta lgdy
        lda lr + 1
        sta lgdy + 1
        stx sdy
        ; Z
        lda #0
        ldx #3
:       sta acc,x
        dex
        bpl :-
        ldx #0                          ; dx * cos
        ldy #0
        jsr vterm
        jsr acc_add
        ldx #1                          ; dy * sin
        ldy #1
        jsr vterm
        jsr acc_add
        lda acc
        sta vz
        lda acc + 1
        sta vz + 1
        lda acc + 2
        sta vz + 2
        ; X
        lda #0
        ldx #3
:       sta acc,x
        dex
        bpl :-
        ldx #0                          ; dx * sin
        ldy #1
        jsr vterm
        jsr acc_add
        ldx #1                          ; - dy * cos
        ldy #0
        jsr vterm
        jsr acc_sub
        lda acc
        sta vx
        lda acc + 1
        sta vx + 1
        lda acc + 2
        sta vx + 2
        rts

; er = dx or dy (X = 0 / 1) times cos or sin (Y = 0 / 1) >> 10, signed.
vterm:  lda sdx,x
        and #$40
        bne @zero
        lda csg,y
        and #$40
        bne @zero
        lda csg,y
        eor sdx,x
        and #$80
        sta t0                          ; sign of the product
        txa
        asl
        tax
        tya
        asl
        tay
        clc
        lda lgdx,x
        adc lgcos,y
        sta ex
        lda lgdx + 1,x
        adc lgcos + 1,y
        sta ex + 1
        sec
        lda ex
        sbc #<10240
        sta ex
        lda ex + 1
        sbc #>10240
        sta ex + 1
        jsr exp
        lda t0
        jmp er_sign
@zero:  lda #0
        sta er
        sta er + 1
        sta er + 2
        sta er + 3
        rts

acc_add:
        clc
        ldx #0
        ldy #4
:       lda acc,x
        adc er,x
        sta acc,x
        inx
        dey
        bne :-
        rts
acc_sub:
        sec
        ldx #0
        ldy #4
:       lda acc,x
        sbc er,x
        sta acc,x
        inx
        dey
        bne :-
        rts

; Negate er (4 bytes) if A bit 7 is set.
er_sign:
        bpl er_out
neg_er: sec
        ldx #0
        ldy #4
:       lda #0
        sbc er,x
        sta er,x
        inx
        dey
        bne :-
er_out: rts

; Near clip of the v1 end: f = (NEAR - Z1) / (Z2 - Z1) (16 fraction bits),
; X1 += (X2 - X1) f, u1 += length f, Z1 = NEAR.
clip_v1:
        sec
        lda #NEAR
        sbc Z1
        sta lv
        lda #0
        sbc Z1 + 1
        sta lv + 1
        lda #0
        sbc Z1 + 2
        sta lv + 2
        lda #0
        sta lv + 3
        sec
        lda Z2
        sbc Z1
        sta cz
        lda Z2 + 1
        sbc Z1 + 1
        sta cz + 1
        lda Z2 + 2
        sbc Z1 + 2
        sta cz + 2
        jsr clip_f                      ; lgf = log2 f
        sec
        lda X2
        sbc X1
        sta lv
        lda X2 + 1
        sbc X1 + 1
        sta lv + 1
        lda X2 + 2
        sbc X1 + 2
        sta lv + 2
        jsr clip_mul                    ; er = (lv, signed) * f
        clc
        lda X1
        adc er
        sta X1
        lda X1 + 1
        adc er + 1
        sta X1 + 1
        lda X1 + 2
        adc er + 2
        sta X1 + 2
        jsr clip_len                    ; er = length * f
        clc
        lda u1
        adc er
        sta u1
        lda u1 + 1
        adc er + 1
        sta u1 + 1
        lda #NEAR
        sta Z1
        lda #0
        sta Z1 + 1
        sta Z1 + 2
        rts

clip_v2:
        sec
        lda #NEAR
        sbc Z2
        sta lv
        lda #0
        sbc Z2 + 1
        sta lv + 1
        lda #0
        sbc Z2 + 2
        sta lv + 2
        lda #0
        sta lv + 3
        sec
        lda Z1
        sbc Z2
        sta cz
        lda Z1 + 1
        sbc Z2 + 1
        sta cz + 1
        lda Z1 + 2
        sbc Z2 + 2
        sta cz + 2
        jsr clip_f
        sec
        lda X1
        sbc X2
        sta lv
        lda X1 + 1
        sbc X2 + 1
        sta lv + 1
        lda X1 + 2
        sbc X2 + 2
        sta lv + 2
        jsr clip_mul
        clc
        lda X2
        adc er
        sta X2
        lda X2 + 1
        adc er + 1
        sta X2 + 1
        lda X2 + 2
        adc er + 2
        sta X2 + 2
        jsr clip_len
        sec
        lda u2
        sbc er
        sta u2
        lda u2 + 1
        sbc er + 1
        sta u2 + 1
        lda #NEAR
        sta Z2
        lda #0
        sta Z2 + 1
        sta Z2 + 2
        rts

; lgf = log2 of lv / cz (both positive, 24 bits), 1024ths
clip_f: jsr lg
        lda lr
        sta lgf
        lda lr + 1
        sta lgf + 1
        lda cz
        sta lv
        lda cz + 1
        sta lv + 1
        lda cz + 2
        sta lv + 2
        lda #0
        sta lv + 3
        jsr lg
        sec
        lda lgf
        sbc lr
        sta lgf
        lda lgf + 1
        sbc lr + 1
        sta lgf + 1
        rts

; er = lv (24-bit signed) * f
clip_mul:
        lda lv + 2
        sta t7                          ; sign
        bpl :+
        sec
        lda #0
        sbc lv
        sta lv
        lda #0
        sbc lv + 1
        sta lv + 1
        lda #0
        sbc lv + 2
        sta lv + 2
:       lda #0
        sta lv + 3
        lda lv
        ora lv + 1
        ora lv + 2
        bne :+
        sta er
        sta er + 1
        sta er + 2
        sta er + 3
        rts
:       jsr lg
        clc
        lda lr
        adc lgf
        sta ex
        lda lr + 1
        adc lgf + 1
        sta ex + 1
        jsr exp
        lda t7
        jmp er_sign

clip_len:
        ldy #SG_LEN
        lda (ssp),y
        sta lv
        iny
        lda (ssp),y
        sta lv + 1
        lda #0
        sta lv + 2
        jmp clip_mul

; Screen x (8.8, 3 bytes signed: t0-t2) of the view-space point at X
; (X, then Z, 3 bytes each); lgZ = log2 Z.  20480 + 20480 X / Z, held
; to +-2^21.
.ifdef DUME_PROF
project: PS 8
        jsr project_i
        PE 8
        rts
project_i:
.else
project:
.endif
        stx t6
        lda 3,x
        sta lv
        lda 4,x
        sta lv + 1
        lda 5,x
        sta lv + 2
        lda #0
        sta lv + 3
        jsr lg
        lda lr
        sta lgZ
        lda lr + 1
        sta lgZ + 1
        ldx t6
        lda 2,x
        sta t7                          ; sign of X
        bpl :+
        sec
        lda #0
        sbc 0,x
        sta lv
        lda #0
        sbc 1,x
        sta lv + 1
        lda #0
        sbc 2,x
        sta lv + 2
        jmp :++
:       lda 0,x
        sta lv
        lda 1,x
        sta lv + 1
        lda 2,x
        sta lv + 2
:       lda #0
        sta lv + 3
        lda lv
        ora lv + 1
        ora lv + 2
        bne :+
        lda #<20480
        sta t0
        lda #>20480
        sta t1
        lda #0
        sta t2
        rts
:       jsr lg
        clc
        lda lr
        adc #<LG_20480
        sta ex
        lda lr + 1
        adc #>LG_20480
        sta ex + 1
        sec
        lda ex
        sbc lgZ
        sta ex
        lda ex + 1
        sbc lgZ + 1
        sta ex + 1
        jsr exp
        lda er + 3                      ; hold to 2^21
        bne @big
        lda er + 2
        cmp #$20
        bcc :+
@big:   lda #$FF
        sta er
        sta er + 1
        lda #$1F
        sta er + 2
:       lda t7
        bpl :+
        jsr neg_er
:       clc
        lda er
        adc #<20480
        sta t0
        lda er + 1
        adc #>20480
        sta t1
        lda er + 2
        adc #0
        sta t2
        rts

; Scale at the point just projected: 160 * 16 * 4096 / Z, held to
; SMIN-SMAX.  A = high, X = low.
scale_z:
        sec
        lda #<LG_SCALE
        sbc lgZ
        sta ex
        lda #>LG_SCALE
        sbc lgZ + 1
        sta ex + 1
        jsr exp
        lda er + 3
        ora er + 2
        bne @max
        lda er + 1
        cmp #>SMAX
        bcc :+
        bne @max
        lda er
        cmp #<SMAX
        bcs @max
:       lda er + 1
        cmp #>SMIN
        bcc @min
        bne :+
        lda er
        cmp #<SMIN
        bcc @min
:       ldx er
        lda er + 1
        rts
@max:   ldx #<SMAX
        lda #>SMAX
        rts
@min:   ldx #<SMIN
        lda #>SMIN
        rts

; er = u (A low, X high) * S (zero page word at Y) / 16; 0 for u = 0
uscale: sta lv
        stx lv + 1
        ora lv + 1
        bne :+
        sta er
        sta er + 1
        sta er + 2
        sta er + 3
        rts
:       lda #0
        sta lv + 2
        sta lv + 3
        sty t6
        jsr lg
        lda lr
        sta lgu
        lda lr + 1
        sta lgu + 1
        ldx t6
        lda 0,x
        sta lv
        lda 1,x
        sta lv + 1
        lda #0
        sta lv + 2
        sta lv + 3
        jsr lg
        clc
        lda lr
        adc lgu
        sta ex
        lda lr + 1
        adc lgu + 1
        sta ex + 1
        sec
        lda ex
        sbc #<4096
        sta ex
        lda ex + 1
        sbc #>4096
        sta ex + 1
        jmp exp

; dS = (S2 - S1) * 2^24 / span, dUS = (US2 - US1) * 2^16 / span (span =
; sx2 - sx1, 8.8); then the accumulators at the first column's centre.
; Under a column wide: no steps.
.ifdef DUME_PROF
steps: PS 11
        jsr steps_i
        PE 11
        rts
steps_i:
.else
steps:
.endif
  sec
        lda sx2
        sbc sx1
        sta lv
        lda sx2 + 1
        sbc sx1 + 1
        sta lv + 1
        lda sx2 + 2
        sbc sx1 + 2
        sta lv + 2
        lda #0
        sta lv + 3
        lda lv + 2
        ora lv + 1
        bne :+
        jmp @flat
:       jsr lg
        lda lr
        sta lgspan
        lda lr + 1
        sta lgspan + 1
        ; dS
        sec
        lda S2
        sbc S1
        sta lv
        lda S2 + 1
        sbc S1 + 1
        sta lv + 1
        lda #0
        sbc #0
        sta lv + 2                      ; sign: 0 or $FF
        ldx #dS
        lda #>(24 * 1024)
        jsr dstep
        ; dUS
        sec
        lda US2
        sbc US1
        sta lv
        lda US2 + 1
        sbc US1 + 1
        sta lv + 1
        lda US2 + 2
        sbc US1 + 2
        sta lv + 2
        ldx #dUS
        lda #>(16 * 1024)
        jsr dstep
        ; x0 = c1 * 256 + 128 - sx1 (>= 0)
        sec
        lda #128
        sbc sx1
        sta lv
        lda c1
        sbc sx1 + 1
        sta lv + 1
        lda #0
        sbc sx1 + 2
        sta lv + 2
        lda #0
        sta lv + 3
        lda lv
        ora lv + 1
        ora lv + 2
        bne :+
        sta lgx0                        ; x0 = 0: no offset
        sta lgx0 + 1
        lda #$FF
        sta x0z
        bne @acc
:       lda #0
        sta x0z
        jsr lg
        lda lr
        sta lgx0
        lda lr + 1
        sta lgx0 + 1
@acc:   ; Sacc = S1 << 16 + dS * x0 / 256
        lda #0
        sta Sacc
        sta Sacc + 1
        lda S1
        sta Sacc + 2
        lda S1 + 1
        sta Sacc + 3
        ldx #dS
        jsr offset
        clc
        ldx #0
        ldy #4
:       lda Sacc,x
        adc er,x
        sta Sacc,x
        inx
        dey
        bne :-
        ; USacc = US1 << 8 + dUS * x0 / 256
        lda #0
        sta USacc
        lda US1
        sta USacc + 1
        lda US1 + 1
        sta USacc + 2
        lda US1 + 2
        sta USacc + 3
        ldx #dUS
        jsr offset
        clc
        ldx #0
        ldy #4
:       lda USacc,x
        adc er,x
        sta USacc,x
        inx
        dey
        bne :-
        rts
@flat:  lda #0
        ldx #3
:       sta dS,x
        sta dUS,x
        dex
        bpl :-
        sta Sacc
        sta Sacc + 1
        sta USacc
        lda S1
        sta Sacc + 2
        lda S1 + 1
        sta Sacc + 3
        lda US1
        sta USacc + 1
        lda US1 + 1
        sta USacc + 2
        lda US1 + 2
        sta USacc + 3
        rts

; The step at X (4 bytes): lv (24-bit signed) * 2^(A * 256 / 1024... A is
; the high byte of the shift in 1024ths) / span.
dstep:  stx t6
        sta dsh
        lda lv + 2
        sta t7
        bpl :+
        sec
        lda #0
        sbc lv
        sta lv
        lda #0
        sbc lv + 1
        sta lv + 1
        lda #0
        sbc lv + 2
        sta lv + 2
:       lda #0
        sta lv + 3
        lda lv
        ora lv + 1
        ora lv + 2
        bne :+
        ldx t6
        sta 0,x
        sta 1,x
        sta 2,x
        sta 3,x
        rts
:       jsr lg
        sec
        lda lr
        sbc lgspan
        sta ex
        lda lr + 1
        sbc lgspan + 1
        clc
        adc dsh
        sta ex + 1
        bvc :+
        lda #$7F                        ; past 2^31: as big as it goes
        sta ex + 1
:       jsr exp
        lda t7
        jsr er_sign
        ldx t6
        lda er
        sta 0,x
        lda er + 1
        sta 1,x
        lda er + 2
        sta 2,x
        lda er + 3
        sta 3,x
        rts

; er = (step at X) * x0 / 256, signed
offset: lda x0z
        bne @zero
        lda 3,x
        sta t7
        bpl :+
        sec
        lda #0
        sbc 0,x
        sta lv
        lda #0
        sbc 1,x
        sta lv + 1
        lda #0
        sbc 2,x
        sta lv + 2
        lda #0
        sbc 3,x
        sta lv + 3
        jmp :++
:       lda 0,x
        sta lv
        lda 1,x
        sta lv + 1
        lda 2,x
        sta lv + 2
        lda 3,x
        sta lv + 3
:       lda lv
        ora lv + 1
        ora lv + 2
        ora lv + 3
        beq @zero
        jsr lg
        sec
        lda lr
        sbc #<8192
        sta ex
        lda lr + 1
        sbc #>8192
        sta ex + 1
        clc
        lda ex
        adc lgx0
        sta ex
        lda ex + 1
        adc lgx0 + 1
        sta ex + 1
        bvc :+
        lda #$7F
        sta ex + 1
:       jsr exp
        lda t7
        jmp er_sign
@zero:  lda #0
        sta er
        sta er + 1
        sta er + 2
        sta er + 3
        rts

; The seg's heights, flags, light and textures.
.ifdef DUME_PROF
seg_prep: PS 13
        jsr seg_prep_i
        PE 13
        rts
seg_prep_i:
.else
seg_prep:
.endif
        ldx fsec
        sec
        lda ce_lo,x
        sbc viewz
        sta h_top
        lda ce_hi,x
        sbc viewz + 1
        sta h_top + 1
        sec
        lda fl_lo,x
        sbc viewz
        sta h_bot
        lda fl_hi,x
        sbc viewz + 1
        sta h_bot + 1
        ; light: the sector's, one darker along x, one lighter along y
        lda sec_light,x
        ldy #SG_FL
        sta t0
        lda (ssp),y
        sta sflags
        asl
        bcc :+
        inc t0                          ; bit 7: lighter
:       asl
        bcc :+
        dec t0                          ; bit 6: darker
:       lda t0
        bpl :+
        lda #0
:       cmp #16
        bcc :+
        lda #15
:       ldx #0                          ; lptr = lighttab + light * 64
        stx lptr
        lsr
        ror lptr
        lsr
        ror lptr
        clc
        adc #>lighttab
        sta lptr + 1
        lda lptr
        clc
        adc #<lighttab
        sta lptr
        bcc :+
        inc lptr + 1
:       lda #0
        sta has_up
        sta has_lo
        sta has_mid
        lda bsec
        cmp #$FF
        bne @two
        ; one-sided
        lda #1
        sta markc
        sta markf
        sta closed
        ldy #SG_TM
        lda (ssp),y
        beq :+
        sta has_mid
        ldx #0
        jsr tex_cache
        ldy #SG_TT0                     ; tm = tt0 + top
        lda (ssp),y
        clc
        adc h_top
        sta t0
        lda #0
        adc h_top + 1
        ldx #0
        jsr set_tm
:       jmp @lgs
@two:   ldx bsec
        sec
        lda ce_lo,x
        sbc viewz
        sta h_high
        lda ce_hi,x
        sbc viewz + 1
        sta h_high + 1
        sec
        lda fl_lo,x
        sbc viewz
        sta h_low
        lda fl_hi,x
        sbc viewz + 1
        sta h_low + 1
        ldy fsec                        ; both skies: no upper wall
        lda sec_flags,y
        and sec_flags,x
        and #1
        beq :+
        lda h_top
        sta h_high
        lda h_top + 1
        sta h_high + 1
:       lda #0
        sta markc
        sta markf
        sta closed
        lda h_high                      ; markc: high != top or colours differ
        cmp h_top
        bne @mc
        lda h_high + 1
        cmp h_top + 1
        bne @mc
        lda sec_ccol,x
        cmp sec_ccol,y
        beq :+
@mc:    inc markc
:       lda h_low
        cmp h_bot
        bne @mf
        lda h_low + 1
        cmp h_bot + 1
        bne @mf
        lda sec_fcol,x
        cmp sec_fcol,y
        beq :+
@mf:    inc markf
:       ; closed: back ceiling <= front floor, or back floor >= front ceiling
        sec
        lda fl_lo,y
        sbc ce_lo,x
        lda fl_hi,y
        sbc ce_hi,x
        bvc :+
        eor #$80
:       bpl @cl                         ; front floor >= back ceiling
        sec
        lda fl_lo,x
        sbc ce_lo,y
        lda fl_hi,x
        sbc ce_hi,y
        bvc :+
        eor #$80
:       bmi @ncl
@cl:    lda #1
        sta closed
        sta markc
        sta markf
@ncl:   ; an upper wall: texture and high < top
        ldy #SG_TU
        lda (ssp),y
        beq @nup
        sec
        lda h_high
        sbc h_top
        lda h_high + 1
        sbc h_top + 1
        bvc :+
        eor #$80
:       bpl @nup
        lda (ssp),y
        sta has_up
        ldx #1
        jsr tex_cache
        ldy #SG_TT1
        lda (ssp),y
        clc
        adc h_top
        sta t0
        lda #0
        adc h_top + 1
        ldx #1
        jsr set_tm
@nup:   ; a lower wall: texture and low > bottom
        ldy #SG_TL
        lda (ssp),y
        beq @lgs
        sec
        lda h_bot
        sbc h_low
        lda h_bot + 1
        sbc h_low + 1
        bvc :+
        eor #$80
:       bpl @lgs
        lda (ssp),y
        sta has_lo
        ldx #2
        jsr tex_cache
        ldy #SG_TT2
        lda (ssp),y
        clc
        adc h_low
        sta t0
        lda #0
        adc h_low + 1
        ldx #2
        jsr set_tm
@lgs:   ; drawc = markc and (top > 0 or sky); drawf = markf and bottom < 0
        lda #0
        sta drawc
        sta drawf
        lda markc
        beq :+
        ldx fsec
        lda sec_flags,x
        and #1
        bne @dc
        lda h_top + 1
        bmi :+
        ora h_top
        beq :+
@dc:    inc drawc
:       lda markf
        beq :+
        lda h_bot + 1
        bpl :+
        inc drawf
:       ; logs of the heights
        ldx #0
        jsr lg_height
        ldx #2
        jsr lg_height
        lda bsec
        cmp #$FF
        beq :+
        ldx #4
        jsr lg_height
        ldx #6
        jsr lg_height
:       lda #0
        sta lastf_ok
        sta lastf_ok + 1
        rts

; log2 of |height X/2| (h_top, h_bot, h_high, h_low), its sign in hsg
lg_height:
        lda h_top,x
        sta t0
        lda h_top + 1,x
        sta t1
        stx t6
        txa
        lsr
        tay
        lda t1
        and #$80
        sta hsg,y
        bpl :+
        sec
        lda #0
        sbc t0
        sta t0
        lda #0
        sbc t1
        sta t1
:       lda t0
        ora t1
        bne :+
        lda #$40
        sta hsg,y                       ; zero
        rts
:       lda t0
        sta lv
        lda t1
        sta lv + 1
        lda #0
        sta lv + 2
        sta lv + 3
        jsr lg
        ldx t6
        lda lr
        sta lg_h,x
        lda lr + 1
        sta lg_h + 1,x
        rts

; Texture A into cache slot X (0 mid, 1 upper, 2 lower)
tex_cache:
        tay
        lda tx_a0,y
        sta tc_a0,x
        lda tx_a1,y
        sta tc_a1,x
        lda tx_a2,y
        sta tc_a2,x
        lda tx_s0,y
        sta tc_s0,x
        lda tx_s1,y
        sta tc_s1,x
        lda tx_l0,y
        sta tc_l0,x
        lda tx_l1,y
        sta tc_l1,x
        lda tx_l0,y                     ; collen - 1, for the clamp
        sec
        sbc #1
        sta tc_m0,x
        lda tx_l1,y
        sbc #0
        sta tc_m1,x
        lda tx_wmask,y
        sta tc_w,x
        lda #$FF
        sta tc_sh,x                     ; no shade cached
        rts

; tm * 128 (t0 low, A high: a signed map-unit height) into slot X
set_tm: sta t1
        lda #0
        sta t2
        lda t1
        bpl :+
        dec t2
:       ; * 128 = << 7: (t2:t1:t0) << 7 = (t2:t1:t0) << 8 >> 1
        lda t2
        lsr                             ; sign into carry
        lda t1
        ror a
        sta tc_tm2,x
        lda t0
        ror a
        sta tc_tm1,x
        lda #0
        ror a
        sta tc_tm0,x
        rts

; --- a column ----------------------------------------------------------------------
column:
        PCOUNT 5
        inc st_cols
        bne :+
        inc st_cols + 1
:       ; S (16 bits), its log
        lda Sacc + 2
        sta lv
        lda Sacc + 3
        sta lv + 1
        ora lv
        bne :+
        lda #1
        sta lv
:       lda #0
        sta lv + 2
        sta lv + 3
        jsr lg
        lda lr
        sta lgS
        lda lr + 1
        sta lgS + 1
        ldx cc
        lda ccbuf,x
        sta ccB
        lda fcbuf,x
        sta fcB
        ; yl = max(ceil(row of top), cc + 1); yh = min(floor(row of bottom), fc - 1)
        ldx #0
        jsr row_ceil
        ldx ccB
        inx
        stx t0
        cmp t0
        bcs :+
        lda t0
:       sta ylB
        ldx #2
        jsr row_floor
        ldx fcB
        dex
        stx t0
        cmp t0
        bcc :+
        lda t0
:       sta yhB
        ; ceiling: rows cc+1 .. min(yl-1, fc-1)
        lda drawc
        beq @nofc
        ldx ylB
        dex
        cpx ccB
        beq @nofc
        bcc @nofc
        txa                             ; ylB - 1
        ldx fcB
        dex
        stx t0
        cmp t0
        bcc :+
        lda t0
:       sec
        sbc ccB
        beq @nofc
        bcc @nofc
        sta fn
        lda ccB
        sta fy1
        ldx fsec
        lda sec_ccol,x
        sta fcol
        lda #0
        sta fkind
        PS 7
        jsr fill
        PE 7
@nofc:  ; floor: rows max(yh+1, cc+1) .. fc-1
        lda drawf
        beq @noff
        ldx fcB
        dex
        cpx yhB
        beq @noff
        bcc @noff
        lda yhB
        cmp ccB
        bcs :+
        lda ccB
:       sta fy1
        lda fcB
        sec
        sbc #1
        sec
        sbc fy1
        beq @noff
        bcc @noff
        sta fn
        ldx fsec
        lda sec_fcol,x
        sta fcol
        lda #1
        sta fkind
        PS 7
        jsr fill
        PE 7
@noff:  ; the texture step, column and shade
        sec                             ; istep = 2^19 / S
        lda #<(19 * 1024)
        sbc lgS
        sta ex
        lda #>(19 * 1024)
        sbc lgS + 1
        sta ex + 1
        jsr exp
        lda er + 2
        ora er + 3
        beq :+
        lda #$FF
        sta er
        sta er + 1
:       lda er
        sta istep
        lda er + 1
        sta istep + 1
        ; u = US * 16 / S
        lda USacc + 3
        bmi @u0
        sta lv + 2
        lda USacc + 2
        sta lv + 1
        lda USacc + 1
        sta lv
        ora lv + 1
        ora lv + 2
        beq @u0
        lda #0
        sta lv + 3
        jsr lg
        clc
        lda lr
        adc #<4096
        sta ex
        lda lr + 1
        adc #>4096
        sta ex + 1
        sec
        lda ex
        sbc lgS
        sta ex
        lda ex + 1
        sbc lgS + 1
        sta ex + 1
        jsr exp
        lda er
        sta ucol
        lda er + 1
        sta ucol + 1
        jmp :+
@u0:    lda #0
        sta ucol
        sta ucol + 1
:       lda Sacc + 3                    ; shade: lighttab[light][min(63, S >> 8)]
        cmp #64
        bcc :+
        lda #63
:       tay
        lda (lptr),y
        sta shade
        ; the walls
        lda bsec
        cmp #$FF
        bne @two
        lda has_mid
        beq :+
        lda ylB
        sta py1
        lda yhB
        sta py2
        ldx #0
        PS 6
        jsr piece
        PE 6
:       ldx cc
        lda #201
        sta ccbuf,x
        lda #0
        sta fcbuf,x
        jmp mark_solid
@two:   lda has_up
        beq @noup
        ldx #4
        jsr row_floor                   ; mid = min(row of high, fc - 1)
        ldx fcB
        dex
        stx t0
        cmp t0
        bcc :+
        lda t0
:       sta midB
        cmp ylB
        bcc @upno
        lda ylB
        sta py1
        lda midB
        sta py2
        ldx #1
        PS 6
        jsr piece
        PE 6
        lda midB
        sta ccB
        jmp @lower
@upno:  ldx ylB
        dex
        stx ccB
        jmp @lower
@noup:  lda markc
        beq @lower
        ldx ylB
        dex
        stx ccB
@lower: lda has_lo
        beq @nolo
        ldx #6
        jsr row_ceil                    ; mid = max(row of low, cc + 1)
        ldx ccB
        inx
        stx t0
        cmp t0
        bcs :+
        lda t0
:       sta midB
        lda yhB
        cmp midB
        bcc @lono
        lda midB
        sta py1
        lda yhB
        sta py2
        ldx #2
        PS 6
        jsr piece
        PE 6
        lda midB
        sta fcB
        jmp @clips
@lono:  ldx yhB
        inx
        stx fcB
        jmp @clips
@nolo:  lda markf
        beq @clips
        ldx yhB
        inx
        stx fcB
@clips: ldx cc
        lda ccB
        sta ccbuf,x
        lda fcB
        sta fcbuf,x
        ldy fcB                         ; ceilclip >= floorclip - 1: done
        dey
        cpy ccB
        beq mark_solid
        bcc mark_solid
        rts

mark_solid:
        ldx cc
        lda solid,x
        bne :+
        inc solid,x
        inc nsolid
:       rts

; Row of height X (0 top, 2 bottom, 4 high, 6 low) at this column's scale,
; 8.8, into t2:t1 (t2 sign); then the row biased by one and held to 0-202.
; row_ceil rounds up, row_floor down.
row_ceil:
        jsr row_v
        clc
        lda t0
        adc #$FF
        lda t1
        adc #0
        sta t1
        lda t2
        adc #0
        sta t2
        jmp row_b
row_floor:
        jsr row_v
row_b:  ; t2:t1 = row (signed); +1, held to 0-202
        lda t2
        bmi @lo
        bne @hi
        lda t1
        cmp #202
        bcs @hi
        adc #1
        rts
@lo:    lda t1
        cmp #$FF
        bne :+
        lda t2
        cmp #$FF
        bne :+
        lda #0                          ; row -1
        rts
:       lda #0
        rts
@hi:    lda #202
        rts

; t0-t2 = the row of height X (0 top, 2 bottom, 4 high, 6 low) at this
; column, 8.8 signed: the accumulator's bits 8-31
row_v:  txa
        asl
        tax
        lda rowR + 1,x
        sta t0
        lda rowR + 2,x
        sta t1
        lda rowR + 3,x
        sta t2
        rts

; The row accumulators at the first column, and their steps:
; R = 100 * 65536 - h * Sacc / 4096, D = - h * dS / 4096 (16.16 rows),
; for the seg's heights (two, or four for a two-sided seg).
.ifdef DUME_PROF
rows_init: PS 12
        jsr rows_init_i
        PE 12
        rts
rows_init_i:
.else
rows_init:
.endif
        ldx #3
:       lda Sacc,x
        sta lv,x
        dex
        bpl :-
        jsr lg
        sec
        lda lr
        sbc #<12288
        sta lgSa
        lda lr + 1
        sbc #>12288
        sta lgSa + 1
        lda dS + 3                      ; |dS|, its sign, its log
        and #$80
        sta dsg
        ldx #3
:       lda dS,x
        sta lv,x
        dex
        bpl :-
        lda dsg
        bpl :+
        sec
        ldx #0
        ldy #4
@ng:    lda #0
        sbc lv,x
        sta lv,x
        inx
        dey
        bne @ng
:       lda lv
        ora lv + 1
        ora lv + 2
        ora lv + 3
        bne :+
        lda #$40                        ; no step
        sta dsg
        bne @k
:       jsr lg
        sec
        lda lr
        sbc #<12288
        sta lgdS
        lda lr + 1
        sbc #>12288
        sta lgdS + 1
@k:     lda #8                          ; heights: 2, or 4 for a two-sided seg
        ldx bsec
        cpx #$FF
        beq :+
        lda #16
:       sta nrb
        ldx #0                          ; X: 0, 4, 8, 12 into rowR / rowD
@h:     txa
        lsr
        lsr
        tay                             ; Y: the height, 0-3
        lda #0
        sta rowR,x
        sta rowR + 1,x
        sta rowD,x
        sta rowD + 1,x
        sta rowD + 2,x
        sta rowD + 3,x
        lda #100
        sta rowR + 2,x
        lda #0
        sta rowR + 3,x
        lda hsg,y
        and #$40
        beq :+
        jmp @nxt                        ; height 0: row 100, no step
:       stx t6
        sty t5
        tya
        asl
        tay
        clc                             ; R -= h * S / 4096
        lda lg_h,y
        adc lgSa
        sta ex
        lda lg_h + 1,y
        adc lgSa + 1
        sta ex + 1
        jsr exp
        ldy t5
        lda hsg,y
        eor #$80                        ; minus
        jsr er_sign
        ldx t6
        clc
        lda rowR,x
        adc er
        sta rowR,x
        lda rowR + 1,x
        adc er + 1
        sta rowR + 1,x
        lda rowR + 2,x
        adc er + 2
        sta rowR + 2,x
        lda rowR + 3,x
        adc er + 3
        sta rowR + 3,x
        lda dsg                         ; D = - h * dS / 4096
        and #$40
        beq :+
        jmp @nxt
:
        ldy t5
        tya
        asl
        tay
        clc
        lda lg_h,y
        adc lgdS
        sta ex
        lda lg_h + 1,y
        adc lgdS + 1
        sta ex + 1
        jsr exp
        ldy t5
        lda hsg,y
        eor dsg
        eor #$80
        jsr er_sign
        ldx t6
        lda er
        sta rowD,x
        lda er + 1
        sta rowD + 1,x
        lda er + 2
        sta rowD + 2,x
        lda er + 3
        sta rowD + 3,x
@nxt:   txa
        clc
        adc #4
        tax
        cpx nrb
        beq :+
        jmp @h
:       rts

; A fill of fn rows from row fy1 (actual), colour fcol, kind fkind (0
; ceiling, 1 floor), at column cc: skipped if the background has it, merged
; with the seg's last fill of its kind if that one is the column before.
fill:   PCOUNT 3
        ldy fkind
        bne @fl
        lda fcol                        ; ceiling: the background colour, above row 100
        cmp bgc
        bne @keep
        clc
        lda fy1
        adc fn
        cmp #101                        ; last row < 100
        bcs @keep
        rts
@fl:    lda fcol
        cmp bgf
        bne @keep
        lda fy1
        cmp #100
        bcc @keep
        rts
@keep:  lda lastf_ok,y
        beq @new
        ldx lastf_c,y
        inx
        cpx cc
        bne @new
        lda lastf_y,y
        cmp fy1
        bne @new
        lda lastf_n,y
        cmp fn
        bne @new
        lda lastf_v,y
        cmp fcol
        bne @new
        ; one column wider
        lda cc
        sta lastf_c,y
        lda lastf_p,y
        sta t0
        lda lastf_ph,y
        sta t1
        ldy #4
        lda (t0),y
        clc
        adc #1
        sta (t0),y
        inc st_merged
        rts
@new:   lda nf + 1                      ; room?
        cmp #>MAXF
        bcc :+
        lda nf
        cmp #<MAXF
        bcc :+
        rts
:       ldy fkind
        lda frp
        sta lastf_p,y
        lda frp + 1
        sta lastf_ph,y
        lda cc
        sta lastf_c,y
        lda fy1
        sta lastf_y,y
        lda fn
        sta lastf_n,y
        lda fcol
        sta lastf_v,y
        lda #1
        sta lastf_ok,y
        jsr new_fill
fill_next:
        clc
        lda frp
        adc #7
        sta frp
        bcc :+
        inc frp + 1
:       inc fvp
        bne :+
        inc fvp + 1
:       inc nf
        bne :+
        inc nf + 1
:       rts

; Write the fill record at frp: rows fy1, fn, column cc, colour fcol.
new_fill:
        ldx fy1
        clc
        lda rowaddr_lo,x
        adc cc
        sta t0
        lda rowaddr_hi,x
        adc #0
        sta t1
        clc
        lda t0
        adc bufb
        ldy #0
        sta (frp),y
        lda t1
        adc bufb + 1
        iny
        sta (frp),y
        lda bufb2
        iny
        sta (frp),y                     ; +8
        lda #0
        iny
        sta (frp),y                     ; +9
        iny
        lda #1
        sta (frp),y                     ; +10 width
        iny
        lda #0
        sta (frp),y
        iny
        lda fn
        sta (frp),y                     ; +12 height
        ldy #0
        lda fcol
        sta (fvp),y
        rts

; A piece of wall, rows py1-py2 biased, texture slot X, at column cc.
piece:  PCOUNT 4
        lda py2                         ; nothing left of it?
        cmp py1
        bcs :+
        rts
:       lda np + 1
        cmp #>MAXP
        bcc :+
        lda np
        cmp #<MAXP
        bcc :+
        rts
:       stx pk
        dec py1                         ; actual rows
        dec py2
        ; t0 = (tm * 128 + (y1 - 100) * istep) >> 8, held to 0 .. collen - 1
        lda py1
        sec
        sbc #100
        sta t7                          ; signed
        bpl :+
        eor #$FF
        clc
        adc #1
:       sta ma
        lda istep
        sta mb
        lda istep + 1
        sta mb + 1
        jsr mul8x16                     ; mr0-2
        lda t7
        bpl :+
        sec
        lda #0
        sbc mr
        sta mr
        lda #0
        sbc mr + 1
        sta mr + 1
        lda #0
        sbc mr + 2
        sta mr + 2
:       ldx pk
        clc
        lda mr
        adc tc_tm0,x
        and fracmask
        sta pfrac                       ; the first texel's fraction (if the build has them)
        lda mr + 1
        adc tc_tm1,x
        sta t0
        lda mr + 2
        adc tc_tm2,x
        sta t1                          ; t1:t0 = first texel (signed)
        bpl :+
        lda #0
        sta t0
        sta t1
        sta pfrac
:       lda t0                          ; > collen - 1: hold
        cmp tc_m0,x
        lda t1
        sbc tc_m1,x
        bcc :+
        lda tc_m0,x
        sta t0
        lda tc_m1,x
        sta t1
        lda #0
        sta pfrac
:       ; shade * stride (cached per slot)
        lda shade
        cmp tc_sh,x
        beq @shok
        sta tc_sh,x
        sta ma
        lda tc_s0,x
        sta mb
        lda tc_s1,x
        sta mb + 1
        stx t6
        jsr mul8x16
        ldx t6
        clc
        lda mr
        adc tc_a0,x
        sta tc_b0,x
        lda mr + 1
        adc tc_a1,x
        sta tc_b1,x
        lda mr + 2
        adc tc_a2,x
        sta tc_b2,x
@shok:  ; + column * collen
        lda ucol + 1                    ; column = (u >> 1) & wmask
        lsr
        lda ucol
        ror a
        and tc_w,x
        sta ma
        lda tc_l0,x
        sta mb
        lda tc_l1,x
        sta mb + 1
        stx t6
        jsr mul8x16
        ldx t6
        clc
        lda mr
        adc t0
        sta mr
        lda mr + 1
        adc t1
        sta mr + 1
        bcc :+
        inc mr + 2
:       ldy #0
        clc
        lda mr
        adc tc_b0,x
        sta (prp),y                     ; +2 source
        iny
        lda mr + 1
        adc tc_b1,x
        sta (prp),y
        iny
        lda mr + 2
        adc tc_b2,x
        sta (prp),y
        iny
        lda #0
        sta (prp),y                     ; +5
        ; destination: buffer + row * 160 + column
        ldx py1
        clc
        lda rowaddr_lo,x
        adc cc
        sta t0
        lda rowaddr_hi,x
        adc #0
        sta t1
        clc
        lda t0
        adc bufb
        iny
        sta (prp),y                     ; +6
        lda t1
        adc bufb + 1
        iny
        sta (prp),y
        lda bufb2
        iny
        sta (prp),y                     ; +8
        lda #0
        iny
        sta (prp),y                     ; +9
        iny
        lda #1
        sta (prp),y                     ; +10 width
        iny
        lda #0
        sta (prp),y
        iny
        lda py2                         ; +12 height
        sec
        sbc py1
        clc
        adc #1
        sta (prp),y
        ldy #0
        lda istep
        sta (psp),y
        iny
        lda istep + 1
        sta (psp),y
        iny
        lda pfrac
        sta (psp),y
        clc
        lda prp
        adc #11
        sta prp
        bcc :+
        inc prp + 1
:       clc
        lda psp
        adc #3
        sta psp
        bcc :+
        inc psp + 1
:       inc np
        bne :+
        inc np + 1
:       rts


; --- maths ----------------------------------------------------------------------
; Quarter-square products: mset (A = a), then mby (Y = b): X low, A high.
mset:   sta sqp1
        sta sqp2
        eor #$FF
        sta sqp3
        sta sqp4
        rts
mby:    sec
        lda (sqp1),y
        sbc (sqp3),y
        tax
        lda (sqp2),y
        sbc (sqp4),y
        rts

; mr (3 bytes) = ma (8 bits) * mb (16 bits)
mul8x16:
        lda ma
        jsr mset
        ldy mb
        jsr mby
        stx mr
        sta mr + 1
        ldy mb + 1
        jsr mby
        stx mt + 1
        sta mr + 2
        clc
        lda mt + 1
        adc mr + 1
        sta mr + 1
        bcc :+
        inc mr + 2
:       rts

; mr (4 bytes) = ma * mb, 16x16 unsigned
mul16:  lda ma
        jsr mset
        ldy mb
        jsr mby
        stx mr
        sta mr + 1
        ldy mb + 1
        jsr mby
        stx mt                          ; a0 b1
        sta mr + 2
        lda #0
        sta mr + 3
        clc
        lda mt
        adc mr + 1
        sta mr + 1
        bcc :+
        inc mr + 2
:       lda ma + 1
        jsr mset
        ldy mb
        jsr mby                         ; a1 b0
        stx mt
        sta mt + 1
        clc
        lda mt
        adc mr + 1
        sta mr + 1
        lda mt + 1
        adc mr + 2
        sta mr + 2
        bcc :+
        inc mr + 3
:       ldy mb + 1
        jsr mby                         ; a1 b1
        stx mt
        clc
        adc mr + 3
        sta mr + 3
        clc
        lda mt
        adc mr + 2
        sta mr + 2
        bcc :+
        inc mr + 3
:       rts

; mr = ma * mb, signed 16x16 -> 32
.ifdef DUME_PROF
smul16: PS 15
        jsr smul16_i
        PE 15
        rts
smul16_i:
.else
smul16:
.endif
 lda ma + 1
        eor mb + 1
        sta msg
        lda ma + 1
        bpl :+
        sec
        lda #0
        sbc ma
        sta ma
        lda #0
        sbc ma + 1
        sta ma + 1
:       lda mb + 1
        bpl :+
        sec
        lda #0
        sbc mb
        sta mb
        lda #0
        sbc mb + 1
        sta mb + 1
:       jsr mul16
        lda msg
        bpl :+
        sec
        ldx #0
        ldy #4
@n:     lda #0
        sbc mr,x
        sta mr,x
        inx
        dey
        bne @n
:       rts

; lr = 1024 * log2(lv), lv (4 bytes) > 0.  The top byte that is not 0,
; with the next two, is shifted so that the leading 1 is at bit 10; the 10
; bits under it index the table (dume_conv.LG does the same).
lg:     PCOUNT 0
        lda lv + 3
        beq :+
        sta lt4
        lda lv + 2
        sta lt5
        lda lv + 1
        sta lgg
        lda #23                         ; n = 8 k + bl - 1, k = 3
        bne @core
:       lda lv + 2
        beq :+
        sta lt4
        lda lv + 1
        sta lt5
        lda lv
        sta lgg
        lda #15
        bne @core
:       lda lv + 1
        beq :+
        sta lt4
        lda lv
        sta lt5
        lda #0
        sta lgg
        lda #7
        bne @core
:       lda lv
        sta lt4
        lda #0
        sta lt5
        sta lgg
        lda #$FF                        ; -1
@core:  ldy lt4
        clc
        adc bitlen,y                    ; + bl
        sta lt3                         ; n
        ldx bitlen,y
        cpx #3
        bcc @left
        lda @rofs - 3,x                 ; bl 3-8: right by bl - 3 (a ladder)
        sta @rjmp + 1
        lda lt5
        clv
@rjmp:  bvc @rlad
@rlad:  lsr lt4
        ror a
        lsr lt4
        ror a
        lsr lt4
        ror a
        lsr lt4
        ror a
        lsr lt4
        ror a
        tay                             ; index low
        jmp @idx
@left:  dex                             ; bl 1-2: left by 3 - bl
        bne :+
        asl lgg                         ; bl 1: twice
        rol lt5
        rol lt4
:       asl lgg
        rol lt5
        rol lt4
        ldy lt5
@idx:   lda lt4                         ; the table page: index bits 8-9
        and #3
        beq @p0
        cmp #2
        bcc @p1
        beq @p2
        lda log_lo + $300,y
        sta lr
        lda log_hi + $300,y
        jmp @n
@p2:    lda log_lo + $200,y
        sta lr
        lda log_hi + $200,y
        jmp @n
@p1:    lda log_lo + $100,y
        sta lr
        lda log_hi + $100,y
        jmp @n
@p0:    lda log_lo,y
        sta lr
        lda log_hi,y
@n:     sta lgg
        lda lt3
        asl
        asl
        ora lgg
        sta lr + 1
        rts
@rofs:  .byte 15, 12, 9, 6, 3, 0        ; bl 3-8: skip 8 - bl steps of 3 bytes

; The log of the signed 16-bit value at zero page X: lr; X = its sign
; ($80 negative, $40 zero, 0 positive).
lg_signed16:
        lda 1,x
        bpl @pos
        sec
        lda #0
        sbc 0,x
        sta lv
        lda #0
        sbc 1,x
        sta lv + 1
        lda #0
        sta lv + 2
        sta lv + 3
        jsr lg
        ldx #$80
        rts
@pos:   ora 0,x
        bne :+
        sta lr
        sta lr + 1
        ldx #$40
        rts
:       lda 0,x
        sta lv
        lda 1,x
        sta lv + 1
        lda #0
        sta lv + 2
        sta lv + 3
        jsr lg
        ldx #0
        rts

; er (4 bytes) = 2^(ex / 1024), ex signed; 0 below 1, $FFFFFFFF at 2^32
.ifdef DUME_PROF
exp: PS 9
        jsr exp_i
        PE 9
        rts
exp_i:
.else
exp:
.endif
    PCOUNT 1
        lda ex + 1
        bpl :+
        jmp @zero
:       lsr
        lsr
        sta xt                          ; n, 0-31
        ldy ex
        lda ex + 1                      ; the table page: f bits 8-9
        and #3
        beq @p0
        cmp #2
        bcc @p1
        beq @p2
        lda exp_lo + $300,y
        sta er
        lda exp_hi + $300,y
        jmp @m
@p2:    lda exp_lo + $200,y
        sta er
        lda exp_hi + $200,y
        jmp @m
@p1:    lda exp_lo + $100,y
        sta er
        lda exp_hi + $100,y
        jmp @m
@p0:    lda exp_lo,y
        sta er
        lda exp_hi,y
@m:     sta er + 1
        lda #0
        sta er + 2
        sta er + 3
        lda xt
        sec
        sbc #15
        bcc @right
        beq @out
@left:  cmp #8                          ; by bytes
        bcc @lbits
        sbc #8
        ldx er + 2
        stx er + 3
        ldx er + 1
        stx er + 2
        ldx er
        stx er + 1
        ldx #0
        stx er
        beq @left
@lbits: tax
        beq @out
:       asl er
        rol er + 1
        rol er + 2
        rol er + 3
        dex
        bne :-
@out:   rts
@right: eor #$FF                        ; s = 15 - n, 1-15
        adc #1
        cmp #8
        bcs @rbyte
        tax                             ; s 1-7: (m1:m0) >> s, into a ladder
        lda @rofs - 1,x              ; (the branch's offset: self-modifying)
        sta @rjmp + 1
        lda er + 1                      ; m1 >= $80: not zero, the branch is taken
@rjmp:  bne @rlad
@rlad:  lsr a
        ror er
        lsr a
        ror er
        lsr a
        ror er
        lsr a
        ror er
        lsr a
        ror er
        lsr a
        ror er
        lsr a
        ror er
        sta er + 1
        rts
@rbyte: sbc #8                          ; s 8-15: m >> s = m1 >> (s - 8)
        tax
        lda @bofs,x
        sta @bjmp + 1
        lda er + 1
@bjmp:  bne @blad
@blad:  lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        lsr a
        sta er
        lda #0
        sta er + 1
        rts
@rofs:  .byte 18, 15, 12, 9, 6, 3, 0  ; s 1-7: skip 7 - s steps of 3 bytes
@bofs:  .byte 7, 6, 5, 4, 3, 2, 1, 0  ; s - 8 = 0-7: skip 7 - (s - 8) steps
@zero:  lda #0
        sta er
        sta er + 1
        sta er + 2
        sta er + 3
        rts

; pang = the angle of (pdx, pdy), 65536 a turn (id Tech 1's octants)
.ifdef DUME_PROF
point_angle: PS 14
        jsr point_angle_i
        PE 14
        rts
point_angle_i:
.else
point_angle:
.endif
        lda pdx
        ora pdx + 1
        ora pdy
        ora pdy + 1
        bne :+
        sta pang
        sta pang + 1
        rts
:       lda pdx + 1
        sta pa_sx
        bpl :+
        sec
        lda #0
        sbc pdx
        sta pdx
        lda #0
        sbc pdx + 1
        sta pdx + 1
:       lda pdy + 1
        sta pa_sy
        bpl :+
        sec
        lda #0
        sbc pdy
        sta pdy
        lda #0
        sbc pdy + 1
        sta pdy + 1
:       ; dx > dy?
        lda pdy
        cmp pdx
        lda pdy + 1
        sbc pdx + 1
        bcs @dyge
        ; atan(dy / dx)
        ldx #pdy
        ldy #pdx
        jsr at_ratio
        ; dx >= 0: dy >= 0 a, else -a;  dx < 0: dy >= 0 $8000 - a, else $8000 + a
        lda pa_sx
        bmi @xn1
        lda pa_sy
        bpl @out
        jmp @neg
@xn1:   lda pa_sy
        bmi @p8000
        jsr @neg
        jmp @add8000
@p8000: jmp @add8000
@dyge:  ldx #pdx
        ldy #pdy
        jsr at_ratio                    ; atan(dx / dy)
        ; dx >= 0: dy >= 0 $4000 - a, else -$4000 + a;
        ; dx < 0: dy >= 0 $4000 + a, else $C000 - a
        lda pa_sx
        bmi @xn2
        lda pa_sy
        bmi @m4000
        jsr @neg
        jmp @add4000
@m4000: clc
        lda pang + 1
        adc #$C0
        sta pang + 1
        rts
@xn2:   lda pa_sy
        bmi @c000
@add4000:
        clc
        lda pang + 1
        adc #$40
        sta pang + 1
        rts
@c000:  jsr @neg
        clc
        lda pang + 1
        adc #$C0
        sta pang + 1
        rts
@add8000:
        clc
        lda pang + 1
        adc #$80
        sta pang + 1
@out:   rts
@neg:   sec
        lda #0
        sbc pang
        sta pang
        lda #0
        sbc pang + 1
        sta pang + 1
        rts

; pang = atan(small / big), small at zero page X, big at Y (16 bits each)
at_ratio:
        lda 0,x
        ora 1,x
        bne :+
        sta pang
        sta pang + 1
        rts
:       stx t6
        lda 0,y
        sta lv
        lda 1,y
        sta lv + 1
        lda #0
        sta lv + 2
        sta lv + 3
        jsr lg
        lda lr
        sta t0
        lda lr + 1
        sta t1
        ldx t6
        lda 0,x
        sta lv
        lda 1,x
        sta lv + 1
        lda #0
        sta lv + 2
        sta lv + 3
        jsr lg
        sec                             ; d = lg(big) - lg(small) >= 0
        lda t0
        sbc lr
        sta t0
        lda t1
        sbc lr + 1
        sta t1
        cmp #>8192
        bcs @far
        ; atan[d >> 3]
        lsr t1
        ror t0
        lsr t1
        ror t0
        lsr t1
        ror t0
        clc
        lda t1
        adc #>atan_lo
        sta lgp + 1
        ldy t0
        lda (lgp),y
        sta pang
        lda lgp + 1
        clc
        adc #4
        sta lgp + 1
        lda (lgp),y
        sta pang + 1
        rts
@far:   sec                             ; ~ 10430 * 2^-d
        lda #<LG_10430
        sbc t0
        sta ex
        lda #>LG_10430
        sbc t1
        sta ex + 1
        jsr exp
        lda er
        sta pang
        lda er + 1
        sta pang + 1
        rts

; --- time ------------------------------------------------------------------------
; tnow: tlast = the 32-bit CIA 1 count.  tadd (X = result offset): add the
; microseconds since tlast to the current pass's sum, then tnow.
tnow:   jsr tread
        ldx #3
:       lda tcur,x
        sta tlast,x
        dex
        bpl :-
        rts
tadd:   stx t6
        jsr tread
        ; elapsed = tlast - tcur (a down counter)
        sec
        ldx #0
        ldy #4
:       lda tlast,x
        sbc tcur,x
        sta tdiff,x
        inx
        dey
        bne :-
        ldx #3
:       lda tcur,x
        sta tlast,x
        dex
        bpl :-
        lda rbase
        clc
        adc t6
        tay
        ldx #0
        lda #4
        sta t6
        clc
:       lda RESULTS,y
        adc tdiff,x
        sta RESULTS,y
        iny
        inx
        dec t6                          ; (not cpx: the carry must pass)
        bne :-
        rts
; tcur = timer B : timer A, read so the two agree
tread:  lda $DC07
        sta tcur + 3
        lda $DC06
        sta tcur + 2
        lda $DC05
        sta tcur + 1
        lda $DC04
        sta tcur
        lda $DC07
        cmp tcur + 3
        bne tread
        lda $DC06
        cmp tcur + 2
        bne tread
        rts

; Add A (and t0/t1 for radd16b) to the 32-bit counter at RESULTS + rbase + X.
radd16: sta t0
        lda #0
        sta t1
radd16b:
        txa
        clc
        adc rbase
        tay
        clc
        lda RESULTS,y
        adc t0
        sta RESULTS,y
        lda RESULTS + 1,y
        adc t1
        sta RESULTS + 1,y
        lda RESULTS + 2,y
        adc #0
        sta RESULTS + 2,y
        lda RESULTS + 3,y
        adc #0
        sta RESULTS + 3,y
        rts

; --- the benchmark ------------------------------------------------------------------
; RESULTS: "DUME", status (passes done), 3 bytes, then a block of R_SIZE
; bytes a pass.
R_SPEED  = 0                    ; $D031 value
R_FRAMES = 1                    ; frames drawn (1)
R_VFR    = 2                    ; VIC-X frames meanwhile (2)
R_TREND  = 4                    ; microseconds: drawing (records)
R_TDRAIN = 8                    ;   waiting for the lists
R_TFLIP  = 12                   ;   waiting for the frame to show
R_TKICK  = 16                   ;   scatter and list start
R_NODES  = 20                   ; counters, summed
R_SSECS  = 24
R_SEGS   = 28
R_DRAWN  = 32
R_COLS   = 36
R_NF     = 40
R_NP     = 44
R_MERGED = 48
R_BBOX   = 52
R_SIZE   = 56

bench:
.ifdef DUME_PROF
        ldx #0
        lda #0
:       sta PROF,x
        inx
        cpx #$C0
        bne :-
.endif
        ldx #0
        lda #0
:       sta RESULTS,x
        inx
        cpx #8 + 3 * R_SIZE
        bne :-
        lda #'D'
        sta RESULTS
        lda #'U'
        sta RESULTS + 1
        lda #'M'
        sta RESULTS + 2
        lda #'E'
        sta RESULTS + 3
        lda #0
        sta pass
@pass:  ldx pass
        lda speeds,x
        sta $D031
        lda pass_off,x
        sta rbase
        tay
        lda speeds,x
        sta RESULTS + R_SPEED,y
        jsr dma_drain
        lda VICX_FRAME
        sta vfclast
        lda #0
        sta pfr
        sta vfacc
        sta vfacc + 1
@fr:    jsr path_at
        jsr zero_stats
        jsr frame
        jsr add_stats
        inc pfr
        lda pfr
        cmp #PATHN
        bne @fr
        jsr dma_drain
        ldy rbase
        lda pfr
        sta RESULTS + R_FRAMES,y
        jsr vf_count                    ; VIC-X frames, through the counter's wraps
        ldy rbase
        lda vfacc
        sta RESULTS + R_VFR,y
        lda vfacc + 1
        sta RESULTS + R_VFR + 1,y
        inc pass
        lda pass
        sta RESULTS + 4
        cmp #3
        bne @pass
        rts

speeds:   .byte $00, $0F, $8F
pass_off: .byte 8, 8 + R_SIZE, 8 + 2 * R_SIZE

; The camera path: legs between waypoints, PATHN / legs frames each.
path_at:
        lda pfr
        lsr
        lsr
        lsr
        lsr                             ; 16 frames a leg
        tax
        lda pfr
        and #15
        sta t0                          ; 0-15 along the leg
        ; x = wx[k] + (wx[k+1] - wx[k]) * t / 16 (and y, angle)
        lda #<path_x
        ldy #>path_x
        jsr path_lerp
        lda t4
        sta px
        lda t5
        sta px + 1
        lda #<path_y
        ldy #>path_y
        jsr path_lerp
        lda t4
        sta py
        lda t5
        sta py + 1
        lda #<path_a
        ldy #>path_a
        jsr path_lerp
        lda t4
        sta ang
        lda t5
        sta ang + 1
        jsr vf_count
        jsr cell_here
        lda cellv
        cmp #$FF
        beq :+
        sta vsec
:       rts

; vfacc += VIC-X frames since the last call
vf_count:
        lda VICX_FRAME
        tax
        sec
        sbc vfclast
        stx vfclast
        clc
        adc vfacc
        sta vfacc
        bcc :+
        inc vfacc + 1
:       rts

; t5:t4 = table (A:Y, 16-bit words) [X] + ([X+1] - [X]) * t0 / 16
path_lerp:
        sta t6
        sty t7
        stx pleg
        lda pleg
        asl
        tay
        lda (t6),y
        sta t4
        iny
        lda (t6),y
        sta t5
        iny
        sec
        lda (t6),y
        sbc t4
        sta t2
        iny
        lda (t6),y
        sbc t5
        sta t3                          ; difference (signed)
        ; * t0 / 16: arithmetic, via a 16x8 product
        lda t3
        sta msg
        bpl :+
        sec
        lda #0
        sbc t2
        sta t2
        lda #0
        sbc t3
        sta t3
:       lda t0
        sta ma
        lda t2
        sta mb
        lda t3
        sta mb + 1
        jsr mul8x16
        ldx #4
:       lsr mr + 2
        ror mr + 1
        ror mr
        dex
        bne :-
        lda msg
        bpl :+
        sec
        lda #0
        sbc mr
        sta mr
        lda #0
        sbc mr + 1
        sta mr + 1
:       clc
        lda t4
        adc mr
        sta t4
        lda t5
        adc mr + 1
        sta t5
        ldx pleg
        rts

zero_stats:
        lda #0
        ldx #st_end - st_nodes - 1
:       sta st_nodes,x
        dex
        bpl :-
        rts

add_stats:
        lda st_nodes
        sta t0
        lda st_nodes + 1
        sta t1
        ldx #R_NODES
        jsr radd16b
        lda st_ssecs
        sta t0
        lda st_ssecs + 1
        sta t1
        ldx #R_SSECS
        jsr radd16b
        lda st_segs
        sta t0
        lda st_segs + 1
        sta t1
        ldx #R_SEGS
        jsr radd16b
        lda st_drawn
        sta t0
        lda st_drawn + 1
        sta t1
        ldx #R_DRAWN
        jsr radd16b
        lda st_cols
        sta t0
        lda st_cols + 1
        sta t1
        ldx #R_COLS
        jsr radd16b
        lda st_merged
        ldx #R_MERGED
        jsr radd16
        lda st_bbox
        sta t0
        lda st_bbox + 1
        sta t1
        ldx #R_BBOX
        jsr radd16b
        rts

; --- playing ------------------------------------------------------------------------
play:   lda #8 + 3 * R_SIZE             ; play frames count into a 4th block
        sta rbase
        lda VICX_FRAME
        sta vflast
@loop:  jsr move
        jsr zero_stats
        jsr frame
        jmp @loop

; Joystick 2: turn, walk, step sideways; by the VIC-X frames since the
; last frame (up to 8).
move:   lda VICX_FRAME
        sec
        sbc vflast
        beq move                        ; at least one frame
        cmp #9
        bcc :+
        lda #8
:       sta dt
        lda VICX_FRAME
        sta vflast
.ifdef DUME_JOYTEST
        jsr joy_script
.else
        lda $DC00
.endif
        sta joy
        and #$10
        beq @strafe                     ; fire held: left/right step sideways
        lda joy                         ; left: angle up
        and #4
        bne @nl
        ldx dt
:       clc
        lda ang
        adc #<TURN
        sta ang
        lda ang + 1
        adc #>TURN
        sta ang + 1
        dex
        bne :-
@nl:    lda joy
        and #8
        bne @walk
        ldx dt
:       sec
        lda ang
        sbc #<TURN
        sta ang
        lda ang + 1
        sbc #>TURN
        sta ang + 1
        dex
        bne :-
        jmp @walk
@strafe:
        lda joy
        and #4
        bne :+
        lda #$40                        ; left: angle + 90 degrees
        jsr step_dir
:       lda joy
        and #8
        bne @walk
        lda #$C0                        ; right: angle - 90 degrees
        jsr step_dir
@walk:  lda joy
        and #1
        bne :+
        lda #0                          ; forwards
        jsr step_dir
:       lda joy
        and #2
        bne :+
        lda #$80                        ; backwards
        jsr step_dir
:       rts

.ifdef DUME_JOYTEST
; Test build: the joystick from a script (frames, value), and each frame's
; position (x, y, angle, sector) logged at $CD00
joy_script:
        ldx jsi
        lda jsc
        bne :+
        lda jtab,x                      ; next step
        beq @hold
        sta jsc
        inx
        inx
        stx jsi
:       dec jsc
        ldx jsi
        lda jtab - 1,x
        pha
        ldx jlog                        ; log x, y, angle, sector
        cpx #248
        bcs :+
        lda px
        sta $CD00,x
        lda px + 1
        sta $CD01,x
        lda py
        sta $CD02,x
        lda py + 1
        sta $CD03,x
        lda ang
        sta $CD04,x
        lda ang + 1
        sta $CD05,x
        lda vsec
        sta $CD06,x
        lda dt
        sta $CD07,x
        txa
        clc
        adc #8
        sta jlog
:       pla
        rts
@hold:  lda #$FF
        rts
jtab:   .byte 6, $FE, 8, $FB, 10, $FE, 6, $F7, 10, $FE, 0, 0   ; up, left, up, right, up
jsi:    .byte 0
jsc:    .byte 0
jlog:   .byte 0
.endif

TURN  = 400                     ; binary angle units a frame
SPEED = 6                       ; map units a frame

; Step SPEED * dt map units towards angle + A * 256, if the way is clear
; (else along x or y alone).
step_dir:
        clc
        adc ang + 1
        sta t6                          ; direction, high byte
        lda ang
        sta t7
        ; index = direction >> 6 (10 bits)
        lda t6
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        sta t0
        lda t7
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        sta t1
        lda t6
        asl
        asl
        ora t1
        sta t1
        ldx #0                          ; dx from cos, dy from sin
        lda t0
        clc
        adc #1
        and #3
        jsr step_comp
        sta mvx
        stx mvx + 1
        sty mvx + 2
        lda t0
        jsr step_comp
        sta mvy
        stx mvy + 1
        sty mvy + 2
        ; try x and y, then x alone, then y alone
        jsr try_xy
        bcs @ok
        ldx #2
:       lda mvy,x
        sta mvs,x
        lda #0
        sta mvy,x
        dex
        bpl :-
        jsr try_xy
        bcs @ok
        ldx #2
:       lda mvs,x
        sta mvy,x
        lda #0
        sta mvx,x
        dex
        bpl :-
        jsr try_xy
@ok:    rts

; sin table entry (page A, index t1) * SPEED * dt >> 6: 8.8 map units in
; A (fraction), X (low), Y (high)
step_comp:
        clc
        adc #>sin_lo
        sta lgp + 1
        ldy t1
        lda (lgp),y
        sta mb
        lda lgp + 1
        adc #4
        sta lgp + 1
        lda (lgp),y
        sta mb + 1
        sta msg
        bpl :+
        sec
        lda #0
        sbc mb
        sta mb
        lda #0
        sbc mb + 1
        sta mb + 1
:       lda dt
        asl                             ; * 6 = SPEED
        adc dt
        asl
        sta ma
        jsr mul8x16                     ; sin(2.14) * steps: >> 6 for 8.8
        ldx #6
:       lsr mr + 2
        ror mr + 1
        ror mr
        dex
        bne :-
        lda msg
        bpl :+
        sec
        lda #0
        sbc mr
        sta mr
        lda #0
        sbc mr + 1
        sta mr + 1
        lda #0
        sbc mr + 2
        sta mr + 2
:       lda mr
        ldx mr + 1
        ldy mr + 2
        rts

; Move by (mvx, mvy) if the cell there is open and not a step too high.
; Carry set: moved.
try_xy: clc
        lda pxf
        adc mvx
        sta nxf
        lda px
        adc mvx + 1
        sta nx
        lda px + 1
        adc mvx + 2
        sta nx + 1
        clc
        lda pyf
        adc mvy
        sta nyf
        lda py
        adc mvy + 1
        sta ny
        lda py + 1
        adc mvy + 2
        sta ny + 1
        jsr cell_at
        lda cellv
        cmp #$FF
        beq @no
        tax
        ldy vsec                        ; floor[new] - floor[here] <= 24
        sec
        lda fl_lo,x
        sbc fl_lo,y
        sta t0
        lda fl_hi,x
        sbc fl_hi,y
        bmi :+
        bne @no
        lda t0
        cmp #25
        bcs @no
:       sec                             ; ceiling - floor >= 56
        lda ce_lo,x
        sbc fl_lo,x
        sta t0
        lda ce_hi,x
        sbc fl_hi,x
        bmi @no
        bne :+
        lda t0
        cmp #56
        bcc @no
:       stx vsec
        lda nxf
        sta pxf
        lda nx
        sta px
        lda nx + 1
        sta px + 1
        lda nyf
        sta pyf
        lda ny
        sta py
        lda ny + 1
        sta py + 1
        sec
        rts
@no:    clc
        rts

; cellv = the collision grid's cell under (px, py) / (nx, ny), by the REU
cell_here:
        lda px
        sta nx
        lda px + 1
        sta nx + 1
        lda py
        sta ny
        lda py + 1
        sta ny + 1
cell_at:
        sec
        lda nx
        sbc #<GRID_ORG_X
        sta t0
        lda nx + 1
        sbc #>GRID_ORG_X
        sta t1
        bmi @out
        sec
        lda ny
        sbc #<GRID_ORG_Y
        sta t2
        lda ny + 1
        sbc #>GRID_ORG_Y
        sta t3
        bmi @out
        ldx #GRID_SHIFT
:       lsr t1
        ror t0
        lsr t3
        ror t2
        dex
        bne :-
        lda t1
        bne @out
        lda t3
        bne @out
        lda t2
        cmp #GRID_H
        bcs @out
        lda #<cellv
        sta REU_C64
        lda #>cellv
        sta REU_C64 + 1
        clc
        lda #<GRID_X
        adc t0
        sta REU_ADDR
        lda #>GRID_X
        adc t2
        sta REU_ADDR + 1
        lda #^GRID_X
        adc #0
        sta REU_ADDR + 2
        lda #1
        sta REU_LEN
        lda #0
        sta REU_LEN + 1
        sta REU_CTRL
        lda #$91
        sta REU_CMD
        rts
@out:   lda #$FF
        sta cellv
        rts

; --- tables ---------------------------------------------------------------------
.rodata
; the camera path (E1M1): through the first room and out into the next,
; turning, then up to a curved wall; PATHN / 16 legs of 16 frames
path_x: .word (-416) & $FFFF, (-100) & $FFFF, 300, 600, 700
path_y: .word 256, 256, 256, 300, 350
path_a: .word 0, 0, 3641, 10923, 21845

; --- variables ------------------------------------------------------------------
.bss
ssbuf:    .res 2 + 24 * 32      ; a subsector's segs
rowaddr_lo: .res 202            ; row * 160
rowaddr_hi: .res 202
ccbuf:    .res 160              ; ceiling clip + 1, a column
fcbuf:    .res 160              ; floor clip + 1
solid:    .res 160              ; column done
wstk_l:   .res 64               ; walk stack: node, side
wstk_h:   .res 64
wstk_s:   .res 64
bbx_lo:   .res 4                ; box: top, bottom, left, right
bbx_hi:   .res 4
bba1:     .res 2
bba2:     .res 2
bbsp:     .res 2
pa_sx:    .res 1
pa_sy:    .res 1
lgg:      .res 1
lgf:      .res 2
lgSa:     .res 2
lgdS:     .res 2
dsg:      .res 1
nrb:      .res 1
lgu:      .res 2
cz:       .res 3
dsh:      .res 1
bbidx:    .res 1
fracmask: .res 1                ; $FF: the build takes start fractions
pfrac:    .res 1
vcok:     .res 1                ; the vertex cache: valid, map x and y, view X and Z
vcxy:     .res 4
vcv:      .res 6
pleg:     .res 1
mvs:      .res 3
lgspan:   .res 2
lgx0:     .res 2
x0z:      .res 1
segleft:  .res 1
fsec:     .res 1
bsec:     .res 1
sflags:   .res 1
closed:   .res 1
markc:    .res 1
markf:    .res 1
drawc:    .res 1
drawf:    .res 1
has_mid:  .res 1
has_up:   .res 1
has_lo:   .res 1
h_top:    .res 2                ; heights from the eye: top, bottom, high, low
h_bot:    .res 2
h_high:   .res 2
h_low:    .res 2
lg_h:     .res 8                ; their logs
hsg:      .res 4                ; their signs
tc_a0:    .res 3                ; texture cache: mid, upper, lower
tc_a1:    .res 3
tc_a2:    .res 3
tc_s0:    .res 3
tc_s1:    .res 3
tc_l0:    .res 3
tc_l1:    .res 3
tc_m0:    .res 3
tc_m1:    .res 3
tc_w:     .res 3
tc_sh:    .res 3
tc_b0:    .res 3
tc_b1:    .res 3
tc_b2:    .res 3
tc_tm0:   .res 3
tc_tm1:   .res 3
tc_tm2:   .res 3
lastf_ok: .res 2                ; the seg's last fill: ceiling, floor
lastf_p:  .res 2
lastf_ph: .res 2
lastf_c:  .res 2
lastf_y:  .res 2
lastf_n:  .res 2
lastf_v:  .res 2
buf:      .res 1                ; the buffer this frame draws (0-2)
bufb2:    .res 1                ; its third address byte
pend:     .res 1
dispbuf:  .res 1                ; the buffer on show
pendbuf:  .res 1                ; the buffer to show at the next frame start
pendok:   .res 1
prevbuf:  .res 1                ; the buffer the last frame drew
prevok:   .res 1
oldnf:    .res 2
oldnp:    .res 2
tlast:    .res 4
tcur:     .res 4
tdiff:    .res 4
rbase:    .res 1
pass:     .res 1
pfr:      .res 1
vfacc:    .res 2
vflast:   .res 1
vfclast:  .res 1
vsec:     .res 1
cellv:    .res 1
pxf:      .res 1
pyf:      .res 1
nx:       .res 2
ny:       .res 2
nxf:      .res 1
nyf:      .res 1
mvx:      .res 3
mvy:      .res 3
dt:       .res 1
joy:      .res 1
st_nodes: .res 2                ; this frame's counters
st_ssecs: .res 2
st_segs:  .res 2
st_drawn: .res 2
st_cols:  .res 2
st_bbox:  .res 2
st_bbfail: .res 1
st_merged: .res 1
st_end:
