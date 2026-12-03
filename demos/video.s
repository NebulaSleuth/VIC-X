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
; The sound is one byte per sample for the SID's volume register ($D418),
; played by a CIA 2 timer NMI every 126 cycles (PAL; 131 on NTSC) straight
; from XRAM through window 0.  312 samples are exactly two PAL frames, one
; video frame.  The pictures follow the sound: frame k is shown at the
; first frame boundary after sample 312 * k has played, so picture and
; sound cannot drift apart, on PAL or NTSC.  The three voices are held at
; a constant level (test bit, sustain 15) and voices 1 and 2 go through the
; filter, so all eight bits of $D418 (volume, filter modes, voice 3 off)
; move the output: the converter picks, for each 8-bit sample, the value
; whose measured level is nearest.  Those levels differ between SIDs, so
; the clip has a stream and a SID setup for VICE's 6581, its 8580 and the
; C64U's emulated SID.  The player tells them apart with sid_probe.inc
; (voice 3's combined waveforms read back through $D41B): the C64U by the
; sums in the header, an 8580 by triangle plus sawtooth reaching bit 7;
; the top row shows which.
;
; Where the build has CTRL bit 5 (X8, no badlines), the VIC-II's badlines
; are turned off below the text row each frame, so the NMI's timing does
; not jitter by 40 cycles every eighth line.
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
TIMER_PAL  = 126 - 1            ; CIA timer: an underflow every N+1 cycles
TIMER_NTSC = 131 - 1
NUM_TEXT = $0400 + 9            ; "FRAME nnnn/nnnn"

; header fields (tools/vid2vicx.py)
H_FRAMES  = HWIN + 4
H_LMODE   = HWIN + 6
H_PALBANK = HWIN + 7
H_STRIDE  = HWIN + 8
H_FEAT2   = HWIN + 10
H_IDXPAGE = HWIN + 11
H_AUDPAGE = HWIN + 12
H_SPF     = HWIN + 14
H_PALFIRST = HWIN + 16
H_PALCOUNT = HWIN + 17
H_AUD8580 = HWIN + 18           ; the 8580's sound, 0 = the same as the 6581's
H_AUDC64U = HWIN + 20           ; the C64U's emulated SID's sound, 0 = none
H_PROBE   = HWIN + 22           ; the C64U's SID probe sums (sid_probe.inc), 8 bytes
H_SID6581 = HWIN + $40          ; 25 SID registers for each model
H_SID8580 = HWIN + $60
H_SIDC64U = HWIN + $80
SID_TEXT  = $0400 + 26          ; "SID 6581", "SID 8580" or "SID C64U"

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
        ; the header, kept
        lda H_FRAMES
        sta nframes
        lda H_FRAMES + 1
        sta nframes + 1
        lda H_IDXPAGE
        sta idxpage
        jsr sid_probe                   ; the sound and SID setup for this chip
        lda #<H_SID6581
        sta IPTR
        lda #>H_SID6581
        sta IPTR + 1
        lda H_AUDPAGE
        sta audpage
        lda H_AUDPAGE + 1
        sta audpage + 1
        ldx #sid_6581 - sid_labels
        lda H_AUDC64U                   ; the C64U's SID, by its probe sums
        ora H_AUDC64U + 1
        beq @not_c64u
        ldy #7
:       lda probe_sum,y
        cmp H_PROBE,y
        bne @not_c64u
        dey
        bpl :-
        ldx #sid_c64u - sid_labels
        lda #<H_SIDC64U
        sta IPTR
        lda #>H_SIDC64U
        sta IPTR + 1
        lda H_AUDC64U
        sta audpage
        lda H_AUDC64U + 1
        sta audpage + 1
        jmp @sid_ok
@not_c64u:
        lda probe_max                   ; triangle + sawtooth: bit 7 only on an 8580
        bpl @sid_ok
        ldx #sid_8580 - sid_labels
        lda #<H_SID8580
        sta IPTR
        lda #>H_SID8580
        sta IPTR + 1
        lda H_AUD8580
        ora H_AUD8580 + 1
        beq @sid_ok
        lda H_AUD8580
        sta audpage
        lda H_AUD8580 + 1
        sta audpage + 1
@sid_ok:
        ldy #0                          ; "SID ...."
:       lda sid_labels,x
        sta SID_TEXT,y
        inx
        iny
        cpy #8
        bne :-
        ldy #$18                        ; the SID registers, while window 1 shows the header
:       lda (IPTR),y
        sta sid_init,y
        dey
        bpl :-
        lda H_SPF
        sta spf
        lda H_SPF + 1
        sta spf + 1

        ; the palette: XRAM $000100 + first * 4 -> $20000 + first * 4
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
        lda #0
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

        ; the SID as the clip wants it (vid2vicx.py: the voices held at a
        ; constant level, so $D418 moves a DC level, and the filter set up
        ; so its mode bits give more levels)
        ldx #0
:       lda sid_init,x
        sta SID,x
        inx
        cpx #$19
        bne :-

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
        lda #0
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

; due += spf: the sample the next frame waits for, (shown + 1) * spf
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
; window's start, and the timer running.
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
        ldx #TIMER_PAL
        lda $02A6                       ; the KERNAL's PAL flag
        bne :+
        ldx #TIMER_NTSC
:       stx $DD04
        lda #0
        sta $DD05
        lda #$81                        ; timer A underflow -> NMI
        sta $DD0D
        lda #$11                        ; start, continuous, load the latch
        sta $DD0E
        rts

; apos = samples played since the sound started (read twice, since the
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

; The sample NMI: one byte from window 0 to $D418.  39 cycles with the
; NMI's own 7, more once a page.
nmi:    sta nmi_a + 1
smp:    lda AWIN                        ; the address moves on (self-modified)
        sta SID + $18
        inc smp + 1
        beq nmi_hi
        bit $DD0D
nmi_a:  lda #0
irq_stub:
        rti
nmi_hi: inc smp + 2
        lda smp + 2
        cmp #>(AWIN + $2000)
        beq nmi_pg
        bit $DD0D
        jmp nmi_a
nmi_pg: lda #>AWIN                      ; the next 8 KB page
        sta smp + 2
        inc apg
        inc wpage
        bne :+
        inc wpage + 1
:       lda wpage
        sta VICX_W0_PAGEL
        lda wpage + 1
        sta VICX_W0_PAGEH
        bit $DD0D
        jmp nmi_a

.rodata
magic:  .byte "VXVD"
pow_lo: .byte <1000, <100, <10, <1
pow_hi: .byte >1000, >100, >10, >1
title:  .byte $06, $12, $01, $0D, $05, $20      ; "FRAME "
        .byte $20, $20, $20, $20, $2F           ; "nnnn/"
        .byte $20, $20, $20, $20, $20, $20
        .byte 0
sid_labels:                                     ; "SID 6581", "SID 8580", "SID C64U"
sid_6581: .byte $13, $09, $04, $20, $36, $35, $38, $31
sid_8580: .byte $13, $09, $04, $20, $38, $35, $38, $30
sid_c64u: .byte $13, $09, $04, $20, $03, $36, $34, $15

.include "sid_probe.inc"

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
probe_buf: .res 256
sid_init: .res $19
nobadl:  .res 1
nframes: .res 2
idxpage: .res 1
audpage: .res 2
spf:     .res 2
shown:   .res 2                         ; the frame on screen
dfr:     .res 2                         ; the frame being decoded
due:     .res 3                         ; the sample the next frame waits for
apos:    .res 3
apg:     .res 1                         ; sound pages played (NMI)
wpage:   .res 2                         ; window 0's page (NMI)
