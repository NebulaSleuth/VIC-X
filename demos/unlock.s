; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; unlock.s - Unlock: the opener.  An ordinary C64, until it isn't.
;
; It starts as a C64 just switched on: the blue screen, READY. and a
; cursor.  A short BASIC program types itself in, the one that unlocks
; VIC-X (three POKEs of $56 $58 $21 to $D06F, 53359), and RUNs.  Then, in
; time with the music (bar = 96 frames, F counts frames from RUN):
;
;   F 0-32    the unlock: VIC-II colours go through VIC-X palette entries
;             0-15 (CTRL bit 3), and the blue fades to black, the text to
;             white, which a VIC-II alone cannot do
;   F 32-63   a 256-colour picture fades in behind the text (16 palette
;             levels from XRAM, by DMA)
;   F 48-96   the picture escapes the border: the wide window
;             ($20842-$20845) grows to the whole visible frame, the bitmap
;             base moving with it so the picture stays still
;   F 96      bar 2: 112 sprites burst out of the sun (the sprite engine;
;             96 on NTSC, where a frame is shorter): as many as the CPU
;             can move in a frame, with everything else going on
;   F 120     the chip describes itself, read from its own registers:
;             VERSION, CAP_VRAM, CAP_XRAM, CAP_SPR, CAP_SPRLINE, CAP_FEAT
;             and CAP_FEAT2; only what the bits report is listed
;   F 480     bar 6: the logo appears.  It was in the picture all along,
;             drawn in palette entries that matched the sky behind it; the
;             palette brings it out, a band at a time, and then a
;             highlight runs down it.  More sparks.
;
; The floor's grid lines move all the while by palette cycling alone (see
; tools/gen_unlock.py); the CPU rewrites 12 palette entries every second
; frame.  After the music (F 768), SPACE plays it all again.
;
; Without VIC-X (or without enough XRAM, or features) the same program is
; typed, and RUN ends in a BASIC-style error on the stock screen.

NEED_XRAM_MB   = 2
NEED_FEAT      = VICX_FEAT_BITMAP | VICX_FEAT_SPRITES | VICX_FEAT_BLITTER
CPU_TEXT       = $CF00          ; unused: no frame rate readout here
DEMO_OWN_START = start
main           = start          ; (demo.inc's own start-up, never run)
LD_IN          = $3800          ; the loader's buffer, above this program
.include "demo.inc"
.include "assets.inc"
.include "tables.inc"

SCREEN   = $0400
PIC_V    = $00000               ; the 384x272 picture
PIC_W    = 384
PIC_H    = 272
SPARK_V  = $1A000               ; 8 spark patterns, 64 bytes each: 2 colours x 4 sizes
SPARK_0  = SPARK_V + $200       ; an empty one
SPARK_LIVE = SPARK_V + $400     ; 8 slots the sparks show: 2 colours x 4 classes
SPARK_PH = >(SPARK_V / 32)      ; pattern number high byte
LIVE_LO  = <(SPARK_LIVE / 32)
.assert PIC_V + PIC_W * PIC_H <= SPARK_V, error, "picture overruns the sparks"
.assert >(SPARK_V / 32) = >((SPARK_LIVE + 511) / 32), error, "spark slots: one pattern high byte"
.assert (LIVE_LO & 15) = 0, error, "spark slots: the colour and class bits OR in"
PAL_PIC  = VICX_PALETTE + 16 * 4        ; entries 16-255
NORMAL_BASE = 35 * PIC_W + 32           ; the 320x200 window's corner in the picture
ORDER    = (3 << VICX_ORDER_VIC) | (2 << VICX_ORDER_SPR) | (1 << VICX_ORDER_L0)
GRAV     = 6                    ; spark gravity, 1/256 pixel per frame per frame
SPARKS_PAL  = 112               ; sparks: as many as a frame has time for
SPARKS_NTSC = 96
.assert SPARKS_PAL <= SPARKS && SPARKS_PAL .mod 8 = 0 && SPARKS_NTSC .mod 8 = 0, error, "sparks"
MUS_FRAMES = UNLOCK_MUS_FRAMES   ; from build.py: 8 bars of 96
BORDER_C = 3                    ; the border's colour index while the blue goes
CAPS_ROWS  = 8
CAPS_W     = 40

; the timeline, in frames from RUN
F_MORPH  = 0                    ; 33 frames
F_FADE   = 32                   ; 32 frames, 16 levels
F_EDGE   = 48                   ; EDGE_STEPS + 1 frames
F_CLEAR  = 64                   ; 25 frames, a row each
F_GRID   = 64
F_BURST1 = 96
F_CAPS   = 120
F_TXTOUT = 400                  ; 17 frames
F_REVEAL = 480                  ; 32 frames
F_BURST2 = 480
F_SUB    = 500
F_SHIM   = 512
F_END    = MUS_FRAMES

; zero page (BASIC's; it is not running)
F        = $20                  ; 2: frames since RUN
tt       = $22
scr      = $23                  ; 2
ptr      = $25                  ; 2
mk       = $27                  ; lerp: level 0-32
mlo      = $28
mhi      = $29
rlo      = $2A
rhi      = $2B
mq       = $2C
dsrc     = $2D                  ; 3: DMA source
ddst     = $30                  ; 3: DMA destination
dlen     = $33                  ; 2
dz_op    = $35
dz_fl    = $36
cur_row  = $37
cur_col  = $38
blink    = $39
lp_s     = $3A                  ; 2: lerp source RGB
lp_d     = $3C                  ; 2: lerp target RGB
ts       = $3E                  ; 2: typing script
tk       = $40                  ; 2: token string
num      = $42                  ; 2
sgn      = $44
cb_row   = $45
cb_col   = $46
cnt      = $47
g_old    = $48
pt       = $49                  ; a window's frame, kept past lerp_stock
dh       = $4A                  ; 2: DMA rows (2D), 0 = 1D
dss      = $4C                  ; 2: source stride
dds      = $4E                  ; 2: destination stride
dfill    = $50

; sparks: arrays of 256, sprite i at index 2i, so the (lo, hi) pairs that
; go into the sprite table sit next to each other; three 2D DMAs copy
; them in (C64 RAM, page aligned, under nothing).  Positions and velocities
; are 8.8 with a sign byte.  X hi is 0 or 1 (a spark that leaves goes);
; Y hi carries the on bit: above the top it underflows to 3, off, and
; comes back on the way down; 0 = gone.
SPR_MEM  = $C000
sx       = SPR_MEM + $000       ; X lo, X hi       = the table's +0/+1
sy       = SPR_MEM + $100       ; Y lo, Y hi | on  = +2/+3
spp      = SPR_MEM + $200       ; pattern lo, hi   = +4/+5
xf       = SPR_MEM + $300       ; fractions
yf       = SPR_MEM + $301
vxf      = SPR_MEM + $400
vxl      = SPR_MEM + $401
vxh      = SPR_MEM + $500
vyf      = SPR_MEM + $501
vyl      = SPR_MEM + $600
vyh      = SPR_MEM + $601

.code
; --- start-up ------------------------------------------------------------
start:
        sei
        cld
        ldx #$FF
        txs
        lda #$7F                        ; CIA interrupts off: the raster is polled
        sta $DC0D
        sta $DD0D
        lda $DC0D
        lda $DD0D
        lda #0
        sta $D015
        sta $D000                       ; a locked VIC-X mirrors these at $D040/1:
        sta $D001                       ; make sure they cannot read "VX"
        VICX_UNLOCK_SEQ
        ldx #1                          ; status 1: no VIC-X
        lda VICX_ID0
        cmp #$56
        bne @set
        lda VICX_ID1
        cmp #$58
        bne @set
        inx                             ; 2: not enough XRAM
        lda VICX_CAP_XRAM
        cmp #NEED_XRAM_MB
        bcc @set
        inx                             ; 3: a feature missing
        lda VICX_CAP_FEAT
        and #NEED_FEAT
        cmp #NEED_FEAT
        bne @set
        ldx #0
@set:   stx status
        cpx #0
        beq :+
        VICX_LOCK_SEQ                   ; (if it was there at all)
        jmp restart
:
        jsr load_data                   ; (a loading screen only if XRAM lacks it)
        jsr prepare
        VICX_LOCK_SEQ                   ; a stock C64 again, until RUN

restart:
        jsr stock_screen
        lda #<script
        sta ts
        lda #>script
        sta ts + 1
        jsr type_script
        lda status
        beq :+
        jmp fail
:       ldy #25                         ; RUN: the program is running...
:       jsr stock_frame
        dey
        bne :-
        jsr show
        jmp restart

; RUN on a machine that cannot: the error, READY., and the cursor for good
fail:
        ldx status
        lda err_lo - 1,x
        ldy err_hi - 1,x
        jsr print_line
        lda #<txt_ready
        ldy #>txt_ready
        jsr print_line
        lda #0
        sta blink
:       jsr stock_frame
        jmp :-

; --- things done once, while unlocked -----------------------------------
prepare:
        lda #0
        sta VICX_CTRL
        ; the picture into VRAM (2D: 272 rows of 384)
        DMA_DESC 0, VICX_DMA_COPY, VICX_DMA_SRC_XRAM | VICX_DMA_DST_VRAM | VICX_DMA_2D, PIC, PIC_V, PIC_W, PIC_H, PIC_W, PIC_W, 0, 0, VICX_DMA_NONE
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        XRAM_TO_VRAM SPARK_PATS, SPARK_V, SPARK_PATS_LEN
        DMA_DESC 0, VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, SPARK_0, 64, 0, 0, 0, 0, 0, VICX_DMA_NONE
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        ; the VIC-II colours as this machine shows them: entries 0-15
        VICX_P0_SET VICX_PALETTE, VICX_STEP_1
        ldx #0
:       lda VICX_P0_DATA
        sta stock,x
        lda VICX_P0_DATA
        sta stock + 1,x
        lda VICX_P0_DATA
        sta stock + 2,x
        lda VICX_P0_DATA                ; spare
        inx
        inx
        inx
        cpx #48
        bne :-
        jmp caps_build

; --- the stock C64 --------------------------------------------------------
stock_screen:
        lda #$1B
        sta $D011
        lda #$C8
        sta $D016
        lda #$15
        sta $D018
        lda #0
        sta $D015
        lda #14
        sta $D020
        lda #6
        sta $D021
        ldx #0
:       lda #$20
        sta SCREEN,x
        sta SCREEN + $100,x
        sta SCREEN + $200,x
        sta SCREEN + $2E8,x
        lda #14
        sta $D800,x
        sta $D900,x
        sta $DA00,x
        sta $DAE8,x
        inx
        bne :-
        lda #1
        sta cur_row
        lda #<txt_banner1
        ldy #>txt_banner1
        jsr print_line
        lda #<txt_banner2
        ldy #>txt_banner2
        jsr print_line
        inc cur_row
        lda #<txt_ready
        ldy #>txt_ready
        jsr print_line
        lda #0
        sta blink
        rts

; Print the zero-terminated string at Y:A on row cur_row from column 0,
; then move to the next row.
print_line:
        sta ptr
        sty ptr + 1
        lda #0
        sta cur_col
        jsr row_addr
        ldy #0
:       lda (ptr),y
        beq :+
        and #$3F
        sta (scr),y
        iny
        bne :-
:       inc cur_row
        rts

; scr = the screen address of row cur_row
row_addr:
        ldx cur_row
        lda row_lo,x
        sta scr
        lda row_hi,x
        sta scr + 1
        rts

; One frame of the stock screen: wait for it, blink the cursor (16 frames
; on, 16 off, unless it is hidden: blink bit 7).  Keeps Y.
stock_frame:
        tya
        pha
        ldx #0
        jsr wait_line
        lda blink
        bmi @out
        inc blink
        jsr row_addr
        ldy cur_col
        lda blink
        and #$10
        beq :+
        lda #$20
        bne :++
:       lda #$A0                        ; reverse space
:       sta (scr),y
@out:   pla
        tay
        rts

; Type the script at (ts): characters, 13 for RETURN, 1 n to wait n
; frames, 0 to end.  Each key waits a few frames first; the cursor shows
; while typing.
type_script:
        ldy #0
        lda (ts),y
        inc ts
        bne :+
        inc ts + 1
:       cmp #0
        bne :+
        lda #$80                        ; the program runs: no cursor
        sta blink
        jsr row_addr
        ldy cur_col
        lda #$20
        sta (scr),y
        rts
:       cmp #1
        bne @key
        ldy #0
        lda (ts),y
        inc ts
        bne :+
        inc ts + 1
:       tay
:       jsr stock_frame
        dey
        bne :-
        jmp type_script
@key:   pha
        inc cnt
        lda cnt
        and #15
        tax
        ldy key_delay,x
:       jsr stock_frame
        dey
        bne :-
        jsr row_addr
        pla
        cmp #13
        bne @char
        ldy cur_col                     ; RETURN: the cursor moves on
        lda #$20
        sta (scr),y
        inc cur_row
        lda #0
        sta cur_col
        beq @shown
@char:  and #$3F
        ldy cur_col
        sta (scr),y
        inc cur_col
@shown: lda #0                          ; cursor on after a key
        sta blink
        jsr stock_frame
        jmp type_script

; --- the show -------------------------------------------------------------
show:
        VICX_UNLOCK_SEQ                 ; (what the program's POKEs do)
        lda #BORDER_C
        jsr pal_addr                    ; entry 3 = the border's light blue,
        lda stock + 14 * 3              ; so border and text can part ways
        sta VICX_P0_DATA
        lda stock + 14 * 3 + 1
        sta VICX_P0_DATA
        lda stock + 14 * 3 + 2
        sta VICX_P0_DATA
        ; entries 16-255 black
        DMA_DESC 0, VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, PAL_PIC, 240 * 4, 0, 0, 0, 0, 0, VICX_DMA_NONE
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        LAYER_SET VICX_LAYER0, VICX_LMODE_BITMAP8, 0, PIC_V + NORMAL_BASE, 0, 0, 0, PIC_W, 0
        VICX_P0_SET VICX_ORDER, VICX_STEP_1
        lda #ORDER
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA                ; (sprite status, read only)
        sta VICX_P0_DATA                ; wide window: all edges 0
        sta VICX_P0_DATA
        sta VICX_P0_DATA
        sta VICX_P0_DATA
        jsr sprites_init
        jsr edges_init
        ldx #24                         ; SID: silent
        lda #0
:       sta $D400,x
        dex
        bpl :-
        lda #VICX_CTRL_PALMAP           ; VIC-II colours through entries 0-15
        sta ctrl
        sta VICX_CTRL
        ldx #0
        jsr wait_line
        lda #BORDER_C
        sta $D020
        lda #0
        sta F
        sta F + 1
        sta mf
        sta mf + 1
        sta lit
        sta typed
        sta typed + 1
        sta sub_i
        sta shim
        sta b_on
.ifdef UNLOCK_TIMING
        sta t_over
        sta t_max
        sta t_max + 1
        ldx #15
:       sta t_log,x
        dex
        bpl :-
.endif

frame:
        ldx #0
        jsr wait_line
.ifdef UNLOCK_TIMING
        lda VICX_FRAME
        sta t_f0
.endif
        jsr do_edges
        jsr do_music
        jsr do_palette
        jsr do_sparks
        jsr do_text
.ifdef UNLOCK_TIMING
        jsr timing
.endif
        lda F + 1                       ; F stops at 1000: the windows below
        cmp #>1000                      ; never come round again
        bcc :+
        lda F
        cmp #<1000
        bcs @end
:       inc F
        bne @end
        inc F + 1
@end:   lda mf + 1                      ; after the music: SPACE plays it again
        cmp #>MUS_FRAMES
        bcc frame
        lda #$7F
        sta $DC00
.ifndef UNLOCK_REPLAY                   ; test build: no need to press it
        lda $DC01
        and #$10
        bne frame
.endif
        ; back to a stock C64
        lda #0
        sta VICX_CTRL
        sta $D418
        VICX_P0_SET VICX_WIDE_LEFT, VICX_STEP_1
        lda #0
        sta VICX_P0_DATA
        sta VICX_P0_DATA
        sta VICX_P0_DATA
        sta VICX_P0_DATA
        VICX_LOCK_SEQ
:       lda $DC01                       ; until SPACE is let go
        and #$10
        beq :-
        rts

; Is F inside [start, start + len)?  If not, go to `skip'; if so, A = F -
; start.  len 1-255.
.macro WINDOW start, len, skip
        sec
        lda F
        sbc #<(start)
        sta tt
        lda F + 1
        sbc #>(start)
        bne skip
        lda tt
        cmp #len
        bcs skip
.endmacro

; Is F at least `start'?  If not, go to `skip'.
.macro FROM start, skip
        lda F
        cmp #<(start)
        lda F + 1
        sbc #>(start)
        bcc skip
.endmacro

; --- the wide window ---------------------------------------------------
; Copy this machine's growth tables (PAL or NTSC) into place.
edges_init:
        ldx #EDGE_STEPS
        lda $02A6
        beq @ntsc
:       lda edge_t_pal,x
        sta e_t,x
        lda edge_b_pal,x
        sta e_b,x
        lda edge_base0_pal,x
        sta e_b0,x
        lda edge_base1_pal,x
        sta e_b1,x
        lda edge_base2_pal,x
        sta e_b2,x
        dex
        bpl :-
        lda #0                          ; sprites: the frame's top is picture row 0
        sta yoff
        rts
@ntsc:
:       lda edge_t_ntsc,x
        sta e_t,x
        lda edge_b_ntsc,x
        sta e_b,x
        lda edge_base0_ntsc,x
        sta e_b0,x
        lda edge_base1_ntsc,x
        sta e_b1,x
        lda edge_base2_ntsc,x
        sta e_b2,x
        dex
        bpl :-
        lda #35 - 12                    ; picture row 23
        sta yoff
        rts

; Step F - F_EDGE: left and right now (latched per line), the base that
; goes with them and with the top written a frame ago, and the new top and
; bottom (latched at the start of the next frame).
do_edges:
        WINDOW F_EDGE, EDGE_STEPS + 1, @out
        tax
        VICX_P0_SET VICX_WIDE_LEFT, VICX_STEP_1
        lda edge_l,x
        sta VICX_P0_DATA
        sta VICX_P0_DATA
        lda e_t,x
        sta VICX_P0_DATA
        lda e_b,x
        sta VICX_P0_DATA
        VICX_P0_SET VICX_LAYER0 + VICX_L_BASE, VICX_STEP_1
        lda e_b0,x
        sta VICX_P0_DATA
        lda e_b1,x
        sta VICX_P0_DATA
        lda e_b2,x
        sta VICX_P0_DATA
@out:   rts

; --- music: one frame of SID registers from XRAM -------------------------
do_music:
        lda mf + 1
        cmp #>MUS_FRAMES
        bcs @out
        lda mf                          ; MUSIC + mf * 32
        sta dsrc
        lda mf + 1
        sta dsrc + 1
        ldx #5
:       asl dsrc
        rol dsrc + 1
        dex
        bne :-
        clc
        lda dsrc
        adc #<MUSIC
        sta dsrc
        lda dsrc + 1
        adc #>MUSIC
        sta dsrc + 1
        lda #^MUSIC
        adc #0
        sta dsrc + 2
        lda #<mbuf
        sta ddst
        lda #>mbuf
        sta ddst + 1
        lda #0
        sta ddst + 2
        lda #32
        sta dlen
        lda #0
        sta dlen + 1
        lda #VICX_DMA_SRC_XRAM | VICX_DMA_DST_C64
        jsr dma_copy
        ldx #24
:       lda mbuf,x
        sta $D400,x
        dex
        bpl :-
        inc mf
        bne @out
        inc mf + 1
@out:   rts

; Copy dlen bytes from dsrc to ddst with descriptor 0 (A = the flags), and
; wait for it.  dma_go: any operation (dz_op, dz_fl), 2D with dh rows of
; dlen, strides dss and dds, fill byte dfill.
dma_copy:
        sta dz_fl
        lda #VICX_DMA_COPY
        sta dz_op
        lda #0
        sta dh
        sta dh + 1
dma_go:
        DMA_WAIT
        VICX_P0_SET VICX_DMADESC, VICX_STEP_1
        lda dz_op
        sta VICX_P0_DATA
        lda dz_fl
        sta VICX_P0_DATA
        lda dsrc
        sta VICX_P0_DATA
        lda dsrc + 1
        sta VICX_P0_DATA
        lda dsrc + 2
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        lda ddst
        sta VICX_P0_DATA
        lda ddst + 1
        sta VICX_P0_DATA
        lda ddst + 2
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        lda dlen
        sta VICX_P0_DATA
        lda dlen + 1
        sta VICX_P0_DATA
        ldx #0
:       lda dh,x                        ; rows, strides, fill (dh-dfill in order)
        sta VICX_P0_DATA
        inx
        cpx #7
        bne :-
        lda #0
        sta VICX_P0_DATA                ; transparent byte
        lda #VICX_DMA_NONE
        sta VICX_P0_DATA
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        rts

; XRAM (dsrc) to the palette at ddst (entry A), dlen bytes.
pal_dma:
        asl
        php
        asl
        sta ddst
        lda #0
        rol
        plp
        rol                             ; (entry * 4) >> 8, both carries
        sta ddst + 1
        lda #^VICX_PALETTE
        sta ddst + 2
        lda #VICX_DMA_SRC_XRAM | VICX_DMA_DST_VRAM
        jmp dma_copy

; --- the palette --------------------------------------------------------
do_palette:
        ; the unlock: blue to black, text to white
        WINDOW F_MORPH, 33, @nomorph
        sta mk
        lda #6                          ; the background
        ldx #6 * 3
        ldy #black - targets
        jsr lerp_stock
        lda #BORDER_C        ; the border (light blue)
        ldx #14 * 3
        ldy #black - targets
        jsr lerp_stock
        lda #14                         ; the text
        ldx #14 * 3
        ldy #white - targets
        jsr lerp_stock
@nomorph:
        ; the picture fades in: a level every second frame
        WINDOW F_FADE, 32, @nofade
        lsr
        bcs @nofade
        tax
        bne :+
        lda #VICX_CTRL_PALMAP | VICX_CTRL_L0 | VICX_CTRL_BGTRANS
        sta ctrl
        sta VICX_CTRL
:       clc
        lda #<FADES
        adc fade_lo,x
        sta dsrc
        lda #>FADES
        adc fade_hi,x
        sta dsrc + 1
        lda #^FADES
        adc #0
        sta dsrc + 2
        lda #<(240 * 4)
        sta dlen
        lda #>(240 * 4)
        sta dlen + 1
        lda #16
        jsr pal_dma
@nofade:
        ; the floor's lines move toward us: a phase every second frame
        FROM F_GRID, @nogrid
        lda F
        lsr
        bcs @nogrid
        jsr grid_step
@nogrid:
        ; the chip's text fades out, then goes; white and yellow come back
        WINDOW F_TXTOUT, 17, @notxt
        sta pt
        asl
        sta mk
        lda #1
        ldx #1 * 3
        ldy #black - targets
        jsr lerp_stock
        lda #7
        ldx #7 * 3
        ldy #black - targets
        jsr lerp_stock
        lda pt
        cmp #16
        bne @notxt
        jsr caps_clear
        lda #0
        sta mk
        lda #1
        ldx #1 * 3
        ldy #black - targets
        jsr lerp_stock
        lda #7
        ldx #7 * 3
        ldy #black - targets
        jsr lerp_stock
@notxt:
        ; the logo
        WINDOW F_REVEAL, 32, @noreveal
        tax
        clc
        lda #<REVEAL
        adc rev_lo,x
        sta dsrc
        lda #>REVEAL
        adc rev_hi,x
        sta dsrc + 1
        lda #^REVEAL
        adc #0
        sta dsrc + 2
        lda #<(56 * 4)
        sta dlen
        lda #0
        sta dlen + 1
        lda #200
        jsr pal_dma
@noreveal:
        FROM F_SHIM, @noshim
        lda F
        lsr
        bcs @noshim
        inc shim
        lda shim
        and #63
        tax
        clc
        lda #<SHIM
        adc shim_lo,x
        sta dsrc
        lda #>SHIM
        adc shim_hi,x
        sta dsrc + 1
        lda #^SHIM
        adc #0
        sta dsrc + 2
        lda #<(LOGO_BANDS * 4)
        sta dlen
        lda #0
        sta dlen + 1
        lda #200
        jsr pal_dma
@noshim:
        rts

; Move the lit phase one back (the lines come one phase closer) in each of
; the six distance bands: the old one gets the floor's colour, the new one
; the line's.
grid_step:
        lda lit
        sta g_old
        sec
        sbc #1
        and #7
        sta lit
        ldx #0
@band:  txa
        asl
        asl
        asl
        adc #144                        ; (C clear: band < 32)
        sta tt
        adc g_old
        jsr pal_addr
        ldy band3,x
        lda grid_floor,y
        sta VICX_P0_DATA
        lda grid_floor + 1,y
        sta VICX_P0_DATA
        lda grid_floor + 2,y
        sta VICX_P0_DATA
        lda tt
        clc
        adc lit
        jsr pal_addr
        lda grid_line,y
        sta VICX_P0_DATA
        lda grid_line + 1,y
        sta VICX_P0_DATA
        lda grid_line + 2,y
        sta VICX_P0_DATA
        inx
        cpx #6
        bne @band
        rts

; Point port 0 at palette entry A, step 1.  Keeps X and Y.
pal_addr:
        pha
        asl
        asl
        sta VICX_P0_ADDRL
        pla
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        sta VICX_P0_ADDRM
        lda #((VICX_PALETTE >> 16) & 3) | VICX_STEP_1
        sta VICX_P0_ADDRH
        rts

; Entry A = stock colour (offset X in `stock') moved mk/32 of the way to
; the colour at targets + Y.
lerp_stock:
        pha
        txa
        clc
        adc #<stock
        sta lp_s
        lda #>stock
        adc #0
        sta lp_s + 1
        tya
        clc
        adc #<targets
        sta lp_d
        lda #>targets
        adc #0
        sta lp_d + 1
        pla
        jsr pal_addr
        ldy #0
@c:     lda (lp_d),y
        sec
        sbc (lp_s),y
        bcs @up
        eor #$FF                        ; down: |difference| (C clear: + 1)
        adc #1
        jsr mulk
        sta tt
        lda (lp_s),y
        sec
        sbc tt
        jmp @w
@up:    jsr mulk
        clc
        adc (lp_s),y
@w:     sta VICX_P0_DATA
        iny
        cpy #3
        bne @c
        rts

; A = A * mk / 32 (mk 0-32).  Keeps Y.
mulk:   sta mlo
        lda #0
        sta mhi
        sta rlo
        sta rhi
        lda mk
        sta mq
@l:     lsr mq
        bcc @n
        clc
        lda rlo
        adc mlo
        sta rlo
        lda rhi
        adc mhi
        sta rhi
@n:     asl mlo
        rol mhi
        lda mq
        bne @l
        lda rlo
        ldx #5
:       lsr rhi
        ror
        dex
        bne :-
        rts

; --- sparks ---------------------------------------------------------------
; Every entry: off, 8x8, 8-bit, the first pattern; three chained 2D DMAs
; (descriptors 1-3) copy the X, Y and pattern pairs into the table each
; frame.
sprites_init:
        VICX_P0_SET VICX_SPRITES, VICX_STEP_1
        ldx #128
:       lda #0
        sta VICX_P0_DATA                ; X
        sta VICX_P0_DATA
        sta VICX_P0_DATA                ; Y
        sta VICX_P0_DATA                ; off
        sta VICX_P0_DATA                ; pattern
        lda #SPARK_PH
        sta VICX_P0_DATA
        lda #VICX_S_8BIT
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        dex
        bne :-
        ldx #0
:       lda #0
        sta sx,x
        sta sx + 1,x
        sta sy,x
        sta sy + 1,x
        sta spp,x
        lda #SPARK_PH
        sta spp + 1,x
        inx
        inx
        bne :-
        lda #SPARKS_PAL * 2             ; as many as a frame has time for
        ldx $02A6
        bne :+
        lda #SPARKS_NTSC * 2
:       sta sp_end
        DMA_DESC 1, VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM | VICX_DMA_2D, sx, VICX_SPRITES + 0, 2, SPARKS, 2, 8, 0, 0, 2
        DMA_DESC 2, VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM | VICX_DMA_2D, sy, VICX_SPRITES + 2, 2, SPARKS, 2, 8, 0, 0, 3
        DMA_DESC 3, VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM | VICX_DMA_2D, spp, VICX_SPRITES + 4, 2, SPARKS, 2, 8, 0, 0, VICX_DMA_NONE
        lda sp_end
        lsr
        sta tt
        ldx #3
:       lda desc_height_lo - 1,x
        sta VICX_P0_ADDRL
        lda #>(VICX_DMADESC + VICX_D_HEIGHT)
        sta VICX_P0_ADDRM
        lda #((VICX_DMADESC >> 16) & 3) | VICX_STEP_1
        sta VICX_P0_ADDRH
        lda tt
        sta VICX_P0_DATA
        dex
        bne :-
        rts

desc_height_lo:
        .byte <(VICX_DMADESC + 1 * 32 + VICX_D_HEIGHT)
        .byte <(VICX_DMADESC + 2 * 32 + VICX_D_HEIGHT)
        .byte <(VICX_DMADESC + 3 * 32 + VICX_D_HEIGHT)
.assert >(VICX_DMADESC + VICX_D_HEIGHT) = >(VICX_DMADESC + 3 * 32 + VICX_D_HEIGHT), error, "descriptors cross a page"

; Launch the sparks from picture row A (their centre), x 192: the first
; half now, the second (launch2) next frame.
burst:
        sec
        sbc yoff                        ; picture row -> window line
        sbc #4                          ; (C set) the 8x8 pattern's centre
        sta b_y
        lda sp_end
        lsr
        and #$FC                        ; (a multiple of 4: spark_move's step)
        sta tt
        ldx #0
        jsr launch
        lda #0
        sta b_age
        jsr spark_stage                 ; (A = 0) the big ones in every slot
        lda #2                          ; launch2 next
        sta b_on
        lda ctrl
        ora #VICX_CTRL_SPR
        sta ctrl
        sta VICX_CTRL
        rts

launch2:
        lda sp_end
        sta tt
        lsr
        and #$FC
        tax
        jsr launch
        lda #1
        sta b_on
        rts

; Launch sparks X / 2 to tt / 2 - 1.
launch:
        txa
        lsr
        tay
@s:     lda #0
        sta xf,x
        sta yf,x
        sta sx + 1,x
        clc                             ; a little way out already (|d| < 8)
        lda #188
        adc sp_dx,y
        sta sx,x
        clc
        lda b_y
        adc sp_dy,y
        sta sy,x
        lda #VICX_S_ON
        sta sy + 1,x
        lda sp_vxf,y
        sta vxf,x
        lda sp_vxl,y
        sta vxl,x
        lda sp_vxh,y
        sta vxh,x
        lda sp_vyf,y
        sta vyf,x
        lda sp_vyl,y
        sta vyl,x
        cmp #$80                        ; its sign: C = negative
        lda #0
        adc #$FF                        ; $FF + C: 0 if negative, else $FF
        eor #$FF
        sta vyh,x
        tya                             ; slot: colour, class = i & 3
        and #3
        asl
        ora sp_var,y
        ora #LIVE_LO
        sta spp,x
        iny
        inx
        inx
        cpx tt
        bne @s
        rts

do_sparks:
        WINDOW F_BURST1, 1, :+
        lda #130                        ; out of the sun
        jmp burst                       ; (launching is this frame's work)
:       WINDOW F_BURST2, 1, :+
        lda #54                         ; out of the logo
        jmp burst
:       lda b_on
        bne :+
        rts
:       cmp #2
        bne :+
        jmp launch2
:
        inc b_age                       ; the patterns shrink with age,
        lda b_age                       ; and the sparks thin out: all by
        ldx #1                          ; changing the slots' patterns, on
        cmp #41                         ; the frames without a grid step
        beq @stage
        inx
        cmp #73
        beq @stage
        inx
        cmp #101
        beq @stage
        ldx #128                        ; classes 2 and 3 go
        cmp #117
        beq @thin
        ldx #64                         ; class 1
        cmp #129
        beq @thin
        cmp #140
        bne @move
        lda #0                          ; all gone
        sta b_on
        lda ctrl
        and #<~VICX_CTRL_SPR
        sta ctrl
        sta VICX_CTRL
        rts
@stage: txa
        jsr spark_stage
        jmp @move
@thin:  jsr spark_thin
@move:  jsr spark_move
        DMA_WAIT
        lda #1                          ; descriptors 1, 2, 3: into the table
        sta VICX_DMA_CMD
        DMA_WAIT
        rts

; Every slot of both colours: pattern A (size 0-3), by one 2D DMA a
; colour that reads the same 64 bytes four times (source stride 0).
spark_stage:
        asl                             ; SPARK_V + (colour * 4 + A) * 64
        asl
        asl
        asl
        asl
        asl
        sta dsrc
        lda #<SPARK_LIVE
        sta ddst
        lda #>SPARK_LIVE
        sta ddst + 1
        lda #VICX_DMA_COPY
        sta dz_op
        lda #VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM | VICX_DMA_2D
        sta dz_fl
        lda #64
        sta dlen
        sta dds
        lda #4
        sta dh
        lda #0
        sta dlen + 1
        sta dh + 1
        sta dss
        sta dss + 1
        sta dds + 1
        lda #^SPARK_V
        sta dsrc + 2
        sta ddst + 2
        lda #>SPARK_V
        sta dsrc + 1
        jsr dma_go
        lda #(>SPARK_V) + 1             ; the second colour: 4 patterns on
        sta dsrc + 1
        lda #(>SPARK_LIVE) + 1
        sta ddst + 1
        jmp dma_go

; Empty the slots from class X / 64 to class 3, in both colours.
spark_thin:
        stx ddst
        sec
        lda #0
        sbc ddst
        sta dlen                        ; 256 - start: to the end of the colour
        lda #VICX_DMA_FILL
        sta dz_op
        lda #VICX_DMA_DST_VRAM
        sta dz_fl
        lda #0
        sta dlen + 1
        sta dh
        sta dh + 1
        sta dfill
        lda #^SPARK_LIVE
        sta ddst + 2
        lda #>SPARK_LIVE
        sta ddst + 1
        jsr dma_go
        inc ddst + 1
        jmp dma_go

; Move every spark one frame: about 111 cycles each, four to a loop.  At
; 112 (PAL) the busiest frame's work ends near line 293 of 312.
spark_move:
        ldx #0
spark_loop:
.repeat 4, K
.scope
        lda sy + 1 + K * 2,x
        bne live
        jmp next                        ; gone
kill:   lda #0
        sta sy + 1 + K * 2,x
        beq next
live:   clc                             ; X += VX
        lda xf + K * 2,x
        adc vxf + K * 2,x
        sta xf + K * 2,x
        lda sx + K * 2,x
        adc vxl + K * 2,x
        sta sx + K * 2,x
        lda sx + 1 + K * 2,x
        adc vxh + K * 2,x
        cmp #2                          ; left, or past 511: gone
        bcs kill
        sta sx + 1 + K * 2,x
        clc                             ; VY += gravity
        lda vyf + K * 2,x
        adc #GRAV
        sta vyf + K * 2,x
        bcc :+
        inc vyl + K * 2,x
        bne :+
        inc vyh + K * 2,x
:       clc                             ; Y += VY
        lda yf + K * 2,x
        adc vyf + K * 2,x
        sta yf + K * 2,x
        lda sy + K * 2,x
        adc vyl + K * 2,x
        sta sy + K * 2,x
        lda sy + 1 + K * 2,x
        adc vyh + K * 2,x
        sta sy + 1 + K * 2,x
next:
.endscope
.endrep
        txa
        clc
        adc #8
        tax
        cpx sp_end
        beq :+
        jmp spark_loop
:       rts

; --- text -----------------------------------------------------------------
do_text:
        ; the listing goes, a row a frame
        WINDOW F_CLEAR, 25, @noclear
        sta cur_row
        jsr row_addr
        ldy #39
        lda #$20
:       sta (scr),y
        dey
        bpl :-
@noclear:
        ; the chip's own description, a character a frame (spaces free)
        FROM F_CAPS, @nocaps
        jsr caps_type                   ; (caps_clear ends it)
@nocaps:
        FROM F_SUB, @nosub
        lda F
        lsr
        bcs @nosub
        jsr sub_type
@nosub:
        WINDOW F_END, 1, @noend
        ldx #0
:       lda txt_again,x
        beq @noend
        and #$3F
        sta SCREEN + 24 * 40 + 6,x
        lda #15
        sta $D800 + 24 * 40 + 6,x
        inx
        bne :-
@noend:
        rts

; Show the next character of caps_buf (skipping spaces).
caps_type:
@again: lda typed + 1
        cmp #>(CAPS_ROWS * 40)
        bcc :+
        lda typed
        cmp #<(CAPS_ROWS * 40)
        bcs @out
:       clc
        lda typed
        adc #<caps_buf
        sta ptr
        lda typed + 1
        adc #>caps_buf
        sta ptr + 1
        clc
        lda typed
        adc #<(SCREEN + CAPS_ROW0 * 40)
        sta scr
        lda typed + 1
        adc #>(SCREEN + CAPS_ROW0 * 40)
        sta scr + 1
        inc typed
        bne :+
        inc typed + 1
:       ldy #0
        lda (ptr),y
        cmp #$20
        beq @again
        sta (scr),y
        lda scr + 1                     ; its colour: yellow on the first row
        clc
        adc #>($D800 - SCREEN)
        sta scr + 1
        lda typed + 1
        bne :+
        lda typed
        cmp #41
        bcs :+
        lda #7
        sta (scr),y
@out:   rts
:       lda #1
        sta (scr),y
        rts

CAPS_ROW0 = 0

caps_clear:
        lda #<(CAPS_ROWS * 40)          ; nothing more to type
        sta typed
        lda #>(CAPS_ROWS * 40)
        sta typed + 1
        ldx #0
        lda #$20
:       sta SCREEN + CAPS_ROW0 * 40,x
        sta SCREEN + CAPS_ROW0 * 40 + CAPS_ROWS * 40 - 256,x
        inx
        bne :-
        rts
.assert CAPS_ROWS * 40 >= 256 && CAPS_ROWS * 40 <= 512, error, "caps_clear"

; The title's two lines, a character every second frame.
sub_type:
        ldx sub_i
        lda sub_text,x
        beq @out
        inc sub_i
        ldy sub_pos,x
        cmp #$20
        beq @out
        and #$3F
        sta SCREEN + 17 * 40,y
        lda sub_col,x
        sta $D800 + 17 * 40,y
@out:   rts

; --- the chip's description -----------------------------------------------
; Built once from the ID, version and capability registers into caps_buf
; (CAPS_ROWS rows of 40 screen codes): a title row, then one item per
; capability the chip reports, wrapped at CAPS_W columns.  (On VICE's
; model it all just fits: an item that would not is left out.)
caps_build:
        ldx #0
        lda #$20
:       sta caps_buf,x
        sta caps_buf + CAPS_ROWS * 40 - 256,x
        inx
        bne :-
        lda #0
        sta cb_row
        sta cb_col
        ; "VIC-X 0.2 UNLOCKED"
        jsr tok_start
        ldx #<s_vicx
        ldy #>s_vicx
        jsr tok_str
        lda VICX_VERSION
        lsr
        lsr
        lsr
        lsr
        jsr tok_num8
        lda #'.'
        jsr tok_chr
        lda VICX_VERSION
        and #15
        jsr tok_num8
        ldx #<s_unlocked
        ldy #>s_unlocked
        jsr tok_str
        jsr tok_put
        lda #1
        sta cb_row
        lda #0
        sta cb_col
        ; colours, memory
        ldx #<s_colours
        ldy #>s_colours
        jsr tok_word
        lda VICX_CAP_VRAM               ; 8 KB units
        sta num
        lda #0
        sta num + 1
        ldx #3
:       asl num
        rol num + 1
        dex
        bne :-
        jsr tok_start
        jsr tok_num16
        ldx #<s_kbvram
        ldy #>s_kbvram
        jsr tok_str
        jsr tok_put
        jsr tok_start
        lda VICX_CAP_XRAM
        jsr tok_num8
        ldx #<s_mbxram
        ldy #>s_mbxram
        jsr tok_str
        jsr tok_put
        ; sprites
        lda VICX_CAP_FEAT
        and #VICX_FEAT_SPRITES
        beq :+
        jsr tok_start
        lda VICX_CAP_SPR
        jsr tok_num8
        ldx #<s_sprites
        ldy #>s_sprites
        jsr tok_str
        lda VICX_CAP_SPRLINE
        jsr tok_num8
        ldx #<s_aline
        ldy #>s_aline
        jsr tok_str
        jsr tok_put
:       ; CAP_FEAT bits (sprites done)
        lda VICX_CAP_FEAT
        and #VICX_FEAT_TILES | VICX_FEAT_BITMAP | VICX_FEAT_BLITTER | VICX_FEAT_WINDOWS | VICX_FEAT_KAWARI
        ldx #0
        jsr tok_bits
        lda VICX_CAP_FEAT               ; CAP_FEAT2, where there is one
        bpl :+
        lda VICX_CAP_FEAT2
        ldx #8
        jsr tok_bits
:       rts

; One item per set bit of A, names from cap_names (bit n = entry X + n).
tok_bits:
        sta mq
        stx cnt
@bit:   lsr mq
        bcc @skip
        lda cnt
        asl
        tay
        lda cap_names,y
        tax
        lda cap_names + 1,y
        tay
        jsr tok_word
@skip:  inc cnt
        lda mq
        bne @bit
        rts

; Items: built in tok_buf (tok_start, tok_chr, tok_str, tok_num8,
; tok_num16), then placed (tok_put).  tok_word does all of it for a fixed
; string at Y:X.
tok_word:
        jsr tok_start
        jsr tok_str
        jmp tok_put

tok_start:
        lda #0
        sta tok_len
        rts

tok_chr:
        ldy tok_len
        sta tok_buf,y
        inc tok_len
        rts

tok_str:
        stx tk
        sty tk + 1
        ldy #0
:       lda (tk),y
        beq :+
        sty tt
        jsr tok_chr
        ldy tt
        iny
        bne :-
:       rts

tok_num8:
        sta num
        lda #0
        sta num + 1
        ; fall through
; num (0-65535) in decimal, without leading zeros
tok_num16:
        lda #0
        sta sgn                         ; a digit seen
        ldx #4
@digit: ldy #0
@sub:   lda num
        sec
        sbc pow_lo,x
        sta tt
        lda num + 1
        sbc pow_hi,x
        bcc @done
        sta num + 1
        lda tt
        sta num
        iny
        bne @sub
@done:  tya
        bne @show
        cpx #0
        beq @show
        lda sgn
        beq @nextd
        tya
@show:  ora #$30
        stx tt
        jsr tok_chr
        ldx tt
        inc sgn
@nextd: dex
        bpl @digit
        rts

pow_lo: .byte <1, <10, <100, <1000, <10000
pow_hi: .byte >1, >10, >100, >1000, >10000

; Place tok_buf at (cb_row, cb_col), on the next row if it does not fit
; (or nowhere, past the last row); two spaces after it.
tok_put:
        clc
        lda cb_col
        adc tok_len
        cmp #CAPS_W + 1
        bcc :+
        inc cb_row
        lda #0
        sta cb_col
:       lda cb_row
        cmp #CAPS_ROWS
        bcs @out                        ; no room: dropped
        tax
        clc
        lda caps_row_lo,x
        adc cb_col
        sta ptr
        lda caps_row_hi,x
        adc #0
        sta ptr + 1
        ldy #0
:       cpy tok_len
        beq :+
        lda tok_buf,y
        and #$3F
        sta (ptr),y
        iny
        bne :-
:       clc
        lda cb_col
        adc tok_len
        adc #2
        sta cb_col
@out:   rts

.ifdef UNLOCK_TIMING
; Test build (VICX_DEMO_DEFS=UNLOCK_TIMING): at the bottom right, in hex,
; the number of frames whose work ran into the next frame, and the latest
; raster line any frame's work has ended on.
timing:
        lda VICX_FRAME
        cmp t_f0
        beq @inframe
        ldx t_over                      ; log the first 8: F, 2 bytes each
        cpx #8
        bcs :+
        txa
        asl
        tax
        lda F
        sta t_log,x
        lda F + 1
        sta t_log + 1,x
        ldx #0
:       inc t_over
        jmp @show
@inframe:
        lda $D011                       ; the line now, 9 bits
        and #$80
        asl
        rol
        tay
        lda $D012
        cpy t_max + 1
        bcc @show
        bne @new
        cmp t_max
        bcc @show
@new:   sta t_max
        sty t_max + 1
@show:  lda t_over
        lsr
        lsr
        lsr
        lsr
        tax
        lda hexd,x
        sta SCREEN + 24 * 40 + 32
        lda t_over
        and #15
        tax
        lda hexd,x
        sta SCREEN + 24 * 40 + 33
        lda t_max + 1
        ora #$30
        sta SCREEN + 24 * 40 + 36
        lda t_max
        lsr
        lsr
        lsr
        lsr
        tax
        lda hexd,x
        sta SCREEN + 24 * 40 + 37
        lda t_max
        and #15
        tax
        lda hexd,x
        sta SCREEN + 24 * 40 + 38
        ldx #0
        ldy #0
:       lda t_log + 1,x
        jsr @hex
        lda t_log,x
        jsr @hex
        iny
        inx
        inx
        cpx #14
        bne :-
        lda #1
        ldx #38
:       sta $D800 + 24 * 40,x
        dex
        bpl :-
        rts
@hex:   pha
        lsr
        lsr
        lsr
        lsr
        sty tt
        stx num
        tax
        lda hexd,x
        ldy tt
        sta SCREEN + 24 * 40,y
        pla
        and #15
        tax
        lda hexd,x
        iny
        sta SCREEN + 24 * 40,y
        iny
        ldx num
        rts
hexd:   .byte $30, $31, $32, $33, $34, $35, $36, $37, $38, $39, $01, $02, $03, $04, $05, $06
.endif

; --- data -----------------------------------------------------------------
.rodata
row_lo:
.repeat 25, I
        .byte <(SCREEN + I * 40)
.endrep
row_hi:
.repeat 25, I
        .byte >(SCREEN + I * 40)
.endrep
caps_row_lo:
.repeat CAPS_ROWS, I
        .byte <(caps_buf + I * 40)
.endrep
caps_row_hi:
.repeat CAPS_ROWS, I
        .byte >(caps_buf + I * 40)
.endrep
fade_lo:
.repeat 16, I
        .byte <(I * 240 * 4)
.endrep
fade_hi:
.repeat 16, I
        .byte >(I * 240 * 4)
.endrep
rev_lo:
.repeat 32, I
        .byte <(I * 56 * 4)
.endrep
rev_hi:
.repeat 32, I
        .byte >(I * 56 * 4)
.endrep
shim_lo:
.repeat 64, I
        .byte <(I * LOGO_BANDS * 4)
.endrep
shim_hi:
.repeat 64, I
        .byte >(I * LOGO_BANDS * 4)
.endrep
band3:  .byte 0, 3, 6, 9, 12, 15

targets:
black:  .byte 0, 0, 0
white:  .byte 255, 255, 255

; frames before each key: a person typing, not a machine
key_delay: .byte 3, 4, 2, 3, 5, 3, 2, 4, 3, 3, 6, 2, 4, 3, 4, 2

txt_banner1: .byte "    **** COMMODORE 64 BASIC V2 ****", 0
txt_banner2: .byte " 64K RAM SYSTEM  38911 BASIC BYTES FREE", 0
txt_ready:   .byte "READY.", 0

script:
        .byte 1, 50
        .byte "10 REM WAKE UP, VIC-X", 13, 1, 8
        .byte "20 FOR I=1 TO 3:READ K:POKE 53359,K", 13, 1, 6
        .byte "30 NEXT:DATA 86,88,33", 13, 1, 30
        .byte "RUN", 1, 12, 13
        .byte 0

err_lo: .byte <err_novicx, <err_noxram, <err_nofeat
err_hi: .byte >err_novicx, >err_noxram, >err_nofeat
err_novicx: .byte "?VIC-X NOT FOUND  ERROR IN 20", 0
err_noxram: .byte "?OUT OF XRAM (REU)  ERROR IN 20", 0
err_nofeat: .byte "?VIC-X TOO OLD  ERROR IN 20", 0

s_vicx:     .byte "VIC-X ", 0
s_unlocked: .byte " UNLOCKED", 0
s_colours:  .byte "256 COLOURS", 0
s_kbvram:   .byte " KB VRAM", 0
s_mbxram:   .byte " MB XRAM", 0
s_sprites:  .byte " SPRITES, ", 0
s_aline:    .byte " A LINE", 0

cap_names:                             ; CAP_FEAT bits 0-7, then CAP_FEAT2 bits 0-7
        .word f_tiles, f_bitmaps, 0, f_blitter, f_windows, 0, f_kawari, 0
        .word f_hires, f_bitmap2, f_text, f_opaque, f_pixblit, f_math, f_portofs, f_nobadl
f_tiles:    .byte "TILE LAYERS", 0
f_bitmaps:  .byte "BITMAP LAYERS", 0
f_blitter:  .byte "DMA BLITTER", 0
f_windows:  .byte "XRAM WINDOWS", 0
f_kawari:   .byte "KAWARI MODES", 0
f_hires:    .byte "HIRES LAYERS", 0
f_bitmap2:  .byte "2-BIT BITMAPS", 0
f_text:     .byte "TEXT LAYERS", 0
f_opaque:   .byte "OPAQUE COLOUR 0", 0
f_pixblit:  .byte "PIXEL BLITTER", 0
f_math:     .byte "MATHS UNIT", 0
f_portofs:  .byte "PORT OFFSETS", 0
f_nobadl:   .byte "NO BADLINES", 0

; the title: text, screen column (row 17 = 0-39, row 19 = 80-119), colour
.define SUB1 "THE C64, UNLOCKED."
.define SUB2 "A GRAPHICS EXTENSION FOR FPGA C64S"
sub_text:   .byte SUB1, SUB2, 0
sub_pos:
.repeat .strlen(SUB1), I
        .byte (40 - .strlen(SUB1)) / 2 + I
.endrep
.repeat .strlen(SUB2), I
        .byte 80 + (40 - .strlen(SUB2)) / 2 + I
.endrep
sub_col:
.repeat .strlen(SUB1)
        .byte 1
.endrep
.repeat .strlen(SUB2)
        .byte 15
.endrep
txt_again:  .byte "PRESS SPACE TO RUN IT AGAIN", 0

.bss
status:   .res 1                ; 0 VIC-X ready, 1 none, 2 no XRAM, 3 features
stock:    .res 48               ; this machine's VIC-II colours, R G B
mbuf:     .res 32               ; a frame of the music
mf:       .res 2                ; its number
ctrl:     .res 1
lit:      .res 1                ; the floor's lit phase
shim:     .res 1
typed:    .res 2                ; caps_buf characters shown
sub_i:    .res 1
caps_buf: .res CAPS_ROWS * 40
tok_buf:  .res 48
tok_len:  .res 1
e_t:      .res EDGE_STEPS + 1   ; this machine's window growth
e_b:      .res EDGE_STEPS + 1
e_b0:     .res EDGE_STEPS + 1
e_b1:     .res EDGE_STEPS + 1
e_b2:     .res EDGE_STEPS + 1
yoff:     .res 1                ; picture row at the top of the full frame
sp_end:   .res 1                ; 2 * sparks
b_on:     .res 1                ; 0 no sparks, 1 flying, 2 half launched
b_y:      .res 1
b_age:    .res 1
.ifdef UNLOCK_TIMING
t_max:    .res 2
t_f0:     .res 1
t_over:   .res 1
t_log:    .res 16
.endif
