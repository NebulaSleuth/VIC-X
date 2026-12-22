; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; video.s - Video: full-motion video with sound, streamed from XRAM.
;
; The clip (tools/gen_video.py renders it, tools/vid2vicx.py converts it)
; sits in XRAM as one DMA list per frame.  A frame's list copies the
; rectangles that changed since the frame before from XRAM into a decode
; buffer in VRAM, fills the ones that are a single colour, then copies the
; decode buffer into the hidden one of two display buffers (doubling every
; line for the 160x100 mode).  Per frame the CPU reads the frame's index
; entry through XRAM window 1, has descriptor 0 copy the list into VRAM and
; starts the list with one DMA_CMD write; everything else runs in the
; background while the CPU waits.  At the next frame boundary after the
; list is done, and once the sound has reached the frame, the layer base
; flips to the new buffer.
;
; The music is a SID register stream (tools/gen_video.py writes it from the
; same bounce times as the pictures): the 25 registers once a frame, 32
; bytes each, written by a CIA 2 timer NMI straight from XRAM through
; window 0.  Two stream frames make one video frame.  The pictures follow
; the music: frame k is shown at the first frame boundary after the music
; has reached it, so picture and sound cannot drift apart.  Plain SID
; voices sound right on any SID: a real 6581 or 8580, VICE, or the C64U's
; emulation.
;
; The image holds two cuts of the clip.  The first is for PAL: 25 pictures
; a second, a stream of 50 a second, the timer at 19656 cycles (one PAL
; frame), so a picture lasts two frames.  Its header names the page of the
; second, for NTSC: 30 pictures a second, a stream of 60, the timer at
; 17095 cycles (one NTSC frame), so a picture lasts two frames there too.
; An NTSC machine takes the second cut where the image has one; with the
; first cut alone (the disk's) it plays that at 25 a second, the timer at
; 20436 cycles, and pictures last two or three frames.
;
; Where the build has CTRL bit 5 (X8, no badlines), the VIC-II's badlines
; are turned off below the text row each frame, which gives the CPU and
; the DMA engine those cycles.
;
; The format comes from the header in XRAM (layer mode, stride, palette
; bank, the v2 features it needs), so the same program plays a 160x100
; 256-colour clip or a 320x200 2-bit one.  The top row shows the frame
; rate and the frame number.

NEED_XRAM_MB = 16
NEED_FEAT    = VICX_FEAT_BITMAP | VICX_FEAT_BLITTER | VICX_FEAT_WINDOWS
CPU_TEXT     = $0400            ; top row, left
.include "demo.inc"
.include "assets.inc"

; v2 registers and bits, used only where the chip reports them (CAP_FEAT
; bit 7, then CAP_FEAT2): the demo runs on v1.  The v2 line's vicx.inc
; names them.
.ifndef VICX_CAP_FEAT2
VICX_CAP_FEAT2    = $D05C
VICX_FEAT_FEAT2   = $80
VICX_FEAT2_NOBADL = $80
VICX_CTRL_NOBADL  = $20
.endif

BUF1_MID = $80                  ; display buffers at VRAM $00000 and $08000
LISTBUF  = $14000               ; where a frame's list runs from
AWIN     = $4000                ; window 0: the sound
HWIN     = $6000                ; window 1: header, then the frame index
SID      = $D400
; CIA timer: an underflow every N+1 cycles
TIMER_50_PAL  = 312 * 63 - 1    ; 50 a second: one PAL frame (19656 cycles)
TIMER_50_NTSC = 20436 - 1
TIMER_60_PAL  = 16421 - 1       ; 60 a second
TIMER_60_NTSC = 263 * 65 - 1    ; one NTSC frame (17095 cycles)
START_LINE = 100                ; the raster line the timer starts on
NUM_TEXT = $0400 + 9            ; "FRAME nnnn/nnnn"

; header fields (tools/vid2vicx.py)
H_FRAMES  = HWIN + 4
H_LMODE   = HWIN + 6
H_PALBANK = HWIN + 7
H_STRIDE  = HWIN + 8
H_FEAT2   = HWIN + 10
H_IDXPAGE = HWIN + 11
H_AUDPAGE = HWIN + 12
H_SPF     = HWIN + 14           ; stream bytes per video frame
H_PALFIRST = HWIN + 16
H_PALCOUNT = HWIN + 17
H_TICKS   = HWIN + 18           ; stream frames a second (50; 60 in the NTSC cut)
H_NTSC    = HWIN + 20           ; the page of the NTSC cut's header (0: none)

D_SRC   = $F0                   ; 3 bytes: descriptor 0's source...
D_DST   = $F3                   ; 3 bytes
D_LEN   = $F6                   ; 2 bytes
D_FLAGS = $F8
NUM     = $F9                   ; 2 bytes: dec4's number
NPTR    = $FB                   ; 2 bytes: dec4's screen address
IPTR    = $FD                   ; 2 bytes: index entry in window 1

.code
main:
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
        sta VICX_CTRL

        lda VICX_CAP_BLIT               ; the lists run from VRAM (optional)
        and #VICX_BLIT_LIST
        bne :+
        ldx #<msg_nolist
        ldy #>msg_nolist
        jmp demo_fail
:
        lda #0                          ; window 1 on XRAM page 0: the header
        sta VICX_W1_PAGEL
        sta VICX_W1_PAGEH
        lda #VICX_SLOT_6000 | VICX_SLOT_ON
        sta VICX_W1_SLOT
        ldx #3
:       lda HWIN,x
        cmp magic,x
        bne @nodata
        dex
        bpl :-
        lda #0                          ; the header's page: the first cut's,
        sta hpage                       ; or on an NTSC machine the NTSC
        sta hpage + 1                   ; cut's, where the image has one
        lda $02A6                       ; the KERNAL's PAL flag
        bne @cut
        lda H_NTSC
        ora H_NTSC + 1
        beq @cut
        lda H_NTSC
        sta hpage
        lda H_NTSC + 1
        sta hpage + 1
        sta VICX_W1_PAGEH
        lda hpage
        sta VICX_W1_PAGEL
        ldx #3
:       lda HWIN,x
        cmp magic,x
        bne @first
        dex
        bpl :-
        bmi @cut
@first: lda #0                          ; no clip there: the first cut
        sta hpage
        sta hpage + 1
        sta VICX_W1_PAGEL
        sta VICX_W1_PAGEH
@cut:
        lda H_FEAT2                     ; v2 features the clip's mode needs
        beq @feat_ok
        sta tmp
        lda VICX_CAP_FEAT
        and #VICX_FEAT_FEAT2
        beq @nofeat
        lda VICX_CAP_FEAT2
        and tmp
        cmp tmp
        beq @feat_ok
@nofeat:
        ldx #<msg_nobmp2
        ldy #>msg_nobmp2
        jmp demo_fail
@nodata:
        ldx #<msg_nodata
        ldy #>msg_nodata
        jmp demo_fail
@feat_ok:
        lda #0                          ; X8: no badlines below the text row
        sta nobadl
        lda VICX_CAP_FEAT
        and #VICX_FEAT_FEAT2
        beq :+
        lda VICX_CAP_FEAT2
        and #VICX_FEAT2_NOBADL
        beq :+
        lda #VICX_CTRL_NOBADL
        sta nobadl
:
        ; the header, kept (its pages count from the header's own)
        lda H_FRAMES
        sta nframes
        lda H_FRAMES + 1
        sta nframes + 1
        clc
        lda H_IDXPAGE
        adc hpage
        sta idxpage
        lda #0
        adc hpage + 1
        sta idxpage + 1
        clc
        lda H_AUDPAGE                   ; the music's first page
        adc hpage
        sta audpage
        lda H_AUDPAGE + 1
        adc hpage + 1
        sta audpage + 1
        lda H_TICKS
        sta ticks
        lda H_SPF
        sta spf
        lda H_SPF + 1
        sta spf + 1

        ; the palette: the header's page + $000100 + first * 4 -> $20000 + first * 4
        lda H_PALFIRST
        asl
        asl
        sta D_SRC
        sta D_DST
        lda H_PALFIRST
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        sta D_DST + 1
        ora #>$0100
        sta D_SRC + 1
        lda hpage                       ; + page * 8192
        asl
        asl
        asl
        asl
        asl
        ora D_SRC + 1
        sta D_SRC + 1
        lda hpage + 1
        asl
        asl
        asl
        asl
        asl
        sta D_SRC + 2
        lda hpage
        lsr
        lsr
        lsr
        ora D_SRC + 2
        sta D_SRC + 2
        lda #^VICX_PALETTE
        sta D_DST + 2
        lda H_PALCOUNT                  ; count * 4 (256 when 0)
        sta D_LEN
        lda #0
        sta D_LEN + 1
        lda D_LEN
        bne :+
        inc D_LEN + 1
:       asl D_LEN
        rol D_LEN + 1
        asl D_LEN
        rol D_LEN + 1
        jsr dma_xram_to_vram

        ; layer 0: the clip's bitmap mode, buffer 0
        VICX_P0_SET VICX_LAYER0, VICX_STEP_1
        lda H_LMODE
        sta VICX_P0_DATA                ; +0 mode
        lda #0
        ldx #11                         ; +1-+11: map size, base 0, tiles, scroll
:       sta VICX_P0_DATA
        dex
        bne :-
        lda H_STRIDE
        sta VICX_P0_DATA                ; +12-+13 stride
        lda H_STRIDE + 1
        sta VICX_P0_DATA
        lda H_PALBANK
        sta VICX_P0_DATA                ; +14 palette bank (2-bit: and group)
        lda #0
        sta VICX_P0_DATA                ; +15

        VICX_P0_SET VICX_DMALIST, VICX_STEP_1
        lda #<LISTBUF
        sta VICX_P0_DATA
        lda #>LISTBUF
        sta VICX_P0_DATA
        lda #^LISTBUF
        sta VICX_P0_DATA

        ; the text row: "FPS", the frame number of the total, the title
        ldx #0
:       lda title,x
        beq :+
        sta $0400 + 9,x
        inx
        bne :-
:       lda nframes
        sta NUM
        lda nframes + 1
        sta NUM + 1
        lda #<(NUM_TEXT + 11)
        sta NPTR
        lda #>(NUM_TEXT + 11)
        sta NPTR + 1
        jsr dec4

        ; the SID quiet until the music starts
        lda #0
        ldx #$18
:       sta SID,x
        dex
        bpl :-

        ; RAM under the KERNAL: the NMI vector points straight at our handler
        lda #$35
        sta $01
        lda #<nmi
        sta $FFFA
        lda #>nmi
        sta $FFFB
        lda #<irq_stub
        sta $FFFE
        lda #>irq_stub
        sta $FFFF

        ; frame 0 into buffer 0, then show it
        lda #0
        sta shown
        sta shown + 1
        sta dfr
        sta dfr + 1
        jsr decode
        DMA_WAIT
        jsr flip
        lda #VICX_CTRL_L0 | VICX_CTRL_BGTRANS
        sta VICX_CTRL
        jsr audio_start
        jsr next_due
        jsr count_frame
        jsr decode_next

; Each frame: at line 251 put the badlines back (so the text row shows next
; frame) and, if the next picture is decoded and the sound has reached it,
; flip to it and start decoding the one after; at line 58 turn the
; badlines off for the rest of the frame.
loop:
        ldx #251
        jsr wait_line
        lda #VICX_CTRL_L0 | VICX_CTRL_BGTRANS
        sta VICX_CTRL
        lda VICX_DMA_CMD                ; the list still running?
        bmi @wait
        jsr audio_pos                   ; the sound at or past the next frame?
        lda apos + 2
        cmp due + 2
        bcc @wait
        bne @show
        lda apos + 1
        cmp due + 1
        bcc @wait
        bne @show
        lda apos
        cmp due
        bcc @wait
@show:  inc shown                       ; frame shown + 1, decoded into its buffer
        bne :+
        inc shown + 1
:       lda shown
        cmp nframes
        bne @mid
        lda shown + 1
        cmp nframes + 1
        bne @mid
        lda #0                          ; the clip loops: frame 0, sound from its start
        sta shown
        sta shown + 1
        jsr flip
        jsr audio_start
        jmp @shown
@mid:   jsr flip
@shown: jsr next_due
        jsr cpu_end
        jsr count_frame
        jsr decode_next
@wait:  ldx #58
        jsr wait_line
        lda #VICX_CTRL_L0 | VICX_CTRL_BGTRANS
        ora nobadl
        sta VICX_CTRL
        jmp loop

; Show frame `shown': its buffer is shown % 2.
flip:
        VICX_P0_SET VICX_LAYER0 + VICX_L_BASE + 1, VICX_STEP_0
        lda shown
        lsr
        lda #0
        bcc :+
        lda #BUF1_MID
:       sta VICX_P0_DATA
        rts

; Start decoding the frame after `shown' (frame 0 after the last).
decode_next:
        clc
        lda shown
        adc #1
        sta dfr
        lda shown + 1
        adc #0
        sta dfr + 1
        lda dfr
        cmp nframes
        bne decode
        lda dfr + 1
        cmp nframes + 1
        bne decode
        lda #0
        sta dfr
        sta dfr + 1
        ; fall through

; Decode frame `dfr': copy its list into VRAM and start it.  The index
; entry (XRAM address, descriptors) is entry dfr of the index, 2048 to a
; page, read through window 1.
decode:
        lda dfr + 1                     ; page: idxpage + dfr / 2048
        lsr
        lsr
        lsr
        clc
        adc idxpage
        sta VICX_W1_PAGEL
        lda idxpage + 1
        adc #0
        sta VICX_W1_PAGEH
        lda dfr                         ; offset: (dfr % 2048) * 4
        asl
        asl
        sta IPTR
        lda dfr + 1
        and #7
        sta tmp
        lda dfr
        lsr
        lsr
        lsr
        lsr
        lsr
        lsr
        sta IPTR + 1
        lda tmp
        asl
        asl
        ora IPTR + 1
        ora #>HWIN
        sta IPTR + 1
        ldy #0
        lda (IPTR),y
        sta D_SRC
        iny
        lda (IPTR),y
        sta D_SRC + 1
        iny
        lda (IPTR),y
        sta D_SRC + 2
        iny
        lda (IPTR),y                    ; descriptors: * 32 bytes
        sta D_LEN + 1
        lda #0
        lsr D_LEN + 1
        ror
        lsr D_LEN + 1
        ror
        lsr D_LEN + 1
        ror
        sta D_LEN
        lda #<LISTBUF
        sta D_DST
        lda #>LISTBUF
        sta D_DST + 1
        lda #^LISTBUF
        sta D_DST + 2
        jsr dma_xram_to_vram
        lda #VICX_DMA_LIST              ; and run it, in the background
        sta VICX_DMA_CMD
        rts

; Copy D_LEN bytes from XRAM D_SRC to port space D_DST with descriptor 0
; and wait for it.
dma_xram_to_vram:
        VICX_P0_SET VICX_DMADESC, VICX_STEP_1
        lda #VICX_DMA_COPY
        sta VICX_P0_DATA
        lda #VICX_DMA_SRC_XRAM | VICX_DMA_DST_VRAM
        sta VICX_P0_DATA
        lda D_SRC
        sta VICX_P0_DATA
        lda D_SRC + 1
        sta VICX_P0_DATA
        lda D_SRC + 2
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        lda D_DST
        sta VICX_P0_DATA
        lda D_DST + 1
        sta VICX_P0_DATA
        lda D_DST + 2
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        lda D_LEN
        sta VICX_P0_DATA
        lda D_LEN + 1
        sta VICX_P0_DATA
        lda #0
        ldx #8                          ; +12-+19
:       sta VICX_P0_DATA
        dex
        bne :-
        lda #VICX_DMA_NONE
        sta VICX_P0_DATA                ; +20
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        rts

; due += spf: the stream byte the next frame waits for, (shown + 1) * spf
; (audio_start sets it to 0).
next_due:
        clc
        lda due
        adc spf
        sta due
        lda due + 1
        adc spf + 1
        sta due + 1
        lda due + 2
        adc #0
        sta due + 2
        rts

; The frame number (shown + 1) on the text row.
count_frame:
        clc
        lda shown
        adc #1
        sta NUM
        lda shown + 1
        adc #0
        sta NUM + 1
        lda #<(NUM_TEXT + 6)
        sta NPTR
        lda #>(NUM_TEXT + 6)
        sta NPTR + 1
        ; fall through

; NUM (0-9999) as four digits at (NPTR).
dec4:
        ldy #0
@digit: ldx #0
@sub:   lda NUM
        sec
        sbc pow_lo,y
        pha
        lda NUM + 1
        sbc pow_hi,y
        bcc @done
        sta NUM + 1
        pla
        sta NUM
        inx
        bne @sub
@done:  pla
        txa
        ora #$30
        sta (NPTR),y
        iny
        cpy #4
        bne @digit
        rts

; The sound: window 0 on its first page, the NMI's read address at the
; window's start, and the timer running.  The timer starts on raster line
; START_LINE.  Where it counts one frame, every stream frame then comes on
; that line, well away from line 251, where the loop asks how far the
; music is: a picture is shown two frames after the last, never one or
; three.
audio_start:
        lda #$7F                        ; no NMIs while it changes
        sta $DD0D
        lda #0
        sta $DD0E
        lda $DD0D
        lda audpage
        sta wpage
        sta VICX_W0_PAGEL
        lda audpage + 1
        sta wpage + 1
        sta VICX_W0_PAGEH
        lda #VICX_SLOT_4000 | VICX_SLOT_ON
        sta VICX_W0_SLOT
        lda #<AWIN
        sta smp + 1
        lda #>AWIN
        sta smp + 2
        lda #0
        sta apg
        sta due
        sta due + 1
        sta due + 2
        ldy #0                          ; the timer for the stream's rate
        lda ticks                       ; on this machine
        cmp #60
        bne :+
        ldy #4
:       lda $02A6                       ; the KERNAL's PAL flag
        bne :+
        iny
        iny
:       lda timers,y
        sta $DD04
        lda timers + 1,y
        sta $DD05
        ldx #START_LINE
        jsr wait_line
        lda #$81                        ; timer A underflow -> NMI
        sta $DD0D
        lda #$11                        ; start, continuous, load the latch
        sta $DD0E
        rts

; apos = stream bytes played since the music started (read twice, since the
; NMI changes it).
audio_pos:
@again: lda smp + 2
        sta tmp
        lda smp + 1
        sta apos
        lda apg
        sta apos + 2
        lda smp + 2
        cmp tmp
        bne @again
        lda apg
        cmp apos + 2
        bne @again
        lda tmp                         ; apg * 8192 + (hi - >AWIN) * 256 + lo
        sec
        sbc #>AWIN
        sta apos + 1
        lda apos + 2
        asl
        asl
        asl
        asl
        asl
        ora apos + 1
        sta apos + 1
        lda apos + 2
        lsr
        lsr
        lsr
        sta apos + 2
        rts

; The music NMI: one stream frame from window 0 to the SID, the
; registers from $D418 down (so a voice's ADSR is set before its gate),
; then the next 32 bytes, and the next 8 KB page after the window's end.
; About 390 cycles once a frame.
nmi:    pha
        txa
        pha
        ldx #$18
smp:    lda AWIN,x                      ; the address moves on (self-modified)
        sta SID,x
        dex
        bpl smp
        lda smp + 1
        clc
        adc #32
        sta smp + 1
        bcc @done
        inc smp + 2
        lda smp + 2
        cmp #>(AWIN + $2000)
        bne @done
        lda #>AWIN                      ; the next 8 KB page
        sta smp + 2
        inc apg
        inc wpage
        bne :+
        inc wpage + 1
:       lda wpage
        sta VICX_W0_PAGEL
        lda wpage + 1
        sta VICX_W0_PAGEH
@done:  bit $DD0D
        pla
        tax
        pla
irq_stub:
        rti

.rodata
magic:  .byte "VXVD"
timers: .word TIMER_50_PAL, TIMER_50_NTSC, TIMER_60_PAL, TIMER_60_NTSC
pow_lo: .byte <1000, <100, <10, <1
pow_hi: .byte >1000, >100, >10, >1
title:  .byte $06, $12, $01, $0D, $05, $20      ; "FRAME "
        .byte $20, $20, $20, $20, $2F           ; "nnnn/"
        .byte $20, $20, $20, $20, $20, $20
        .byte 0

msg_nolist:
        .byte "THIS BUILD OF VIC-X CANNOT RUN DMA", 13
        .byte "LISTS FROM VRAM (CAP_BLIT BIT 4).", 0
msg_nobmp2:
        .byte "THIS CLIP NEEDS A V2 LAYER MODE", 13
        .byte "(CAP_FEAT2) THAT THIS VIC-X LACKS.", 0
msg_nodata:
        .byte "NO VIDEO IN XRAM.", 0

.bss
tmp:     .res 1
nobadl:  .res 1
nframes: .res 2
hpage:   .res 2                         ; the page of the clip's header
idxpage: .res 2
audpage: .res 2
ticks:   .res 1                         ; stream frames a second
spf:     .res 2
shown:   .res 2                         ; the frame on screen
dfr:     .res 2                         ; the frame being decoded
due:     .res 3                         ; the stream byte the next frame waits for
apos:    .res 3
apg:     .res 1                         ; sound pages played (NMI)
wpage:   .res 2                         ; window 0's page (NMI)
