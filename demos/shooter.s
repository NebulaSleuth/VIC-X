; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; shooter.s - Shooter: a vertical shooter in four levels on a 1 MHz 6510.
;
; The whole visible frame is the playfield (the wide window: 384x272 on PAL,
; 384x223 on NTSC).  Layer 1 is the ground, 16x16 tiles in 256 colours, a
; map of 32x256 tiles (512x4096 pixels) that scrolls down one pixel a frame
; from the bottom of the map to a metal deck at the top, where it stops for
; the end-of-level enemy.  Each of the four levels has its own ground (tiles,
; map and colours, copied from XRAM when it starts), its own wave script,
; and harder numbers than the one before.  Layer 0 is clouds, 4-bit 8x8 tiles in
; one palette bank, two pixels a frame.  Both also slide sideways with the
; ship, the clouds further.  Everything that moves is a sprite of the sprite
; engine, in front of both layers; the VIC-II shows nothing (CTRL bit 5, no
; badlines, where the build has it; otherwise its empty screen stays behind
; the ground).
;
; Sprite entries (a lower entry is in front), groups and hit masks:
;    0-7    score, frame rate, ships, DEMO and the banner: 64x8 sprites with
;           text drawn from the character ROM; no group
;    8-15   explosions; no group
;   16-47   enemy bullets      group 2, hit group 1
;   48      the ship           group 1, hits groups 2 and 3
;   49-55   the ship's shots   group 4, hit group 3
;   56-75   enemies            group 3, hit groups 1 and 4
;   76-77   the end-of-level enemy: one 64x64 pattern, and again mirrored
; A build of VIC-X with fewer entries than 78 needs the demo assembled with
; -D SPR64: 64 entries (6 explosions, 24 bullets, 6 shots, 18 enemies).
; so the collision list holds only bullet/ship, ship/enemy and shot/enemy
; pairs, and the entry numbers say which.  The list is read at the start of
; a frame, for the frame that just ended; that frame showed the table built
; two game steps ago, so an object younger than two steps is left out (its
; entry may have been something else).
;
; A frame: wait for FRAME to change (line 0, where the engine latches the
; sprite table), write the scroll positions, read the collision list, move
; everything and build the next sprite table in RAM, then one DMA transfer
; copies it to $20400.  A changed score digit is one 8x8 blit (2D DMA) from
; the digit patterns into the score sprite's pattern.  Enemy bullets are
; aimed with a divide: the maths unit's where the build has it, a loop
; otherwise.
;
; Enemies follow paths made of straight pieces (tables.inc, from build.py,
; which also makes each level's wave script: what arrives when, where and on
; which path; it is copied from XRAM to RAM with the level).  The demo plays
; itself, without losing ships, until the joystick in port 2 moves or fires;
; then a new game: three ships, one more at every 20,000 points, and back to
; the demo after the last.  A lost ship takes the enemies and bullets in the
; window with it, so the next one starts in the clear.  The artwork is drawn
; by tools/gen_shooter.py.
;
; Test builds: -D SHOOT_SCRIPT plays a scripted joystick (the hand-played
; path: ships lost, GAME OVER); -D SHOOT_V1 ignores CAP_FEAT2 (badlines on,
; the divide in software); -D SHOOT_LOAD ends the run after the level with
; the busiest frame's load as VICE's exit code (see load_line);
; -D SHOOT_LEVEL=n starts at level n.

NEED_XRAM_MB = 2
NEED_FEAT    = VICX_FEAT_TILES | VICX_FEAT_SPRITES | VICX_FEAT_BLITTER
CPU_TEXT     = $C200                ; demo.inc's "FPS nn" (shown by a sprite)
LD_IN        = $3800                ; the loader's buffer, above this program
.include "demo.inc"
.include "assets.inc"
.include "tables.inc"

; --- VRAM ---------------------------------------------------------------
GND_TILES_V = $00000            ; ground tiles, 8-bit 16x16 (up to 64 KB)
GND_MAP_V   = $10000            ; 32 x 256 entries
CLD_TILES_V = $14000            ; cloud tiles, 4-bit 8x8 (up to 12 KB)
CLD_MAP_V   = $17000            ; 64 x 64 entries
SPR32_V     = $19000            ; nine 32x32 patterns
BOSS_V      = $1B800            ; 64x64
SPR16_V     = $1C800            ; three 16x16 patterns
SPR8_V      = $1CC00            ; four 8x8 patterns
DIGITS_V    = $1D000            ; 0-9 and a blank, 8x8 each, for the blits
HUD_V       = $1D400            ; text sprites, 64x8 (512 bytes) each:
BAN_V       = HUD_V + 5 * 512   ;   score (2), frame rate, ships, DEMO; then three banners (2 each)
WAVES_RAM   = $C400             ; the level's wave script, in C64 RAM (up to 3 KB)
.repeat NLEVELS, I
  .assert .ident(.sprintf("GND%d_TILES_LEN", I + 1)) <= GND_MAP_V - GND_TILES_V, error, "ground tiles overrun the ground map"
  .assert .ident(.sprintf("GND%d_TILES_LEN", I + 1)) < $10000, error, "ground tiles: more than one transfer"
  .assert .ident(.sprintf("GND%d_MAP_LEN", I + 1)) = 32 * 256 * 2, error, "the ground map is not 32 x 256"
  .assert .ident(.sprintf("WAVES%d_LEN", I + 1)) <= $0C00, error, "the wave script is over 3 KB"
.endrepeat
.assert NLEVELS <= 8, error, "level tables are indexed with a byte"
.assert CLD_TILES_LEN <= CLD_MAP_V - CLD_TILES_V, error, "cloud tiles overrun the cloud map"
.assert CLD_MAP_LEN = 64 * 64 * 2, error, "the cloud map is not 64 x 64"
.assert SPR32_LEN <= BOSS_V - SPR32_V, error, "32x32 patterns overrun the boss"
.assert BOSS_LEN <= SPR16_V - BOSS_V, error, "boss pattern too long"
.assert SPR16_LEN <= SPR8_V - SPR16_V, error, "16x16 patterns too long"
.assert SPR8_LEN <= DIGITS_V - SPR8_V, error, "8x8 patterns too long"

P_SHIP   = SPR32_V              ; patterns
P_BANK   = SPR32_V + 1 * 1024
P_WING   = SPR32_V + 2 * 1024
P_POD    = SPR32_V + 3 * 1024
P_EXPL   = SPR32_V + 4 * 1024   ; five frames
P_GNAT   = SPR16_V              ; two frames
P_SHOT   = SPR16_V + 2 * 256
P_BULLET = SPR8_V               ; two colours, two frames each
.assert <(P_GNAT / 32) < 248, error, "the gnat's frames cross a page of pattern numbers"
.assert <(P_BULLET / 32) < 248, error, "the bullets' frames cross a page of pattern numbers"
.assert <(P_BANK / 32) <> 0, error, "player: the branch after P_BANK needs a low byte that is not 0"

HUD_BG  = 254                   ; palette entries for the text
HUD_FG  = 255
CHARS   = $C000                 ; screen codes $00-$3F from the character ROM
ORDER   = (3 << VICX_ORDER_SPR) | (2 << VICX_ORDER_L0) | (1 << VICX_ORDER_L1)

; --- sprite entries -------------------------------------------------------
S_FPS    = 2
S_SHIPS  = 3
S_DEMO   = 4
S_BANNER = 5                    ; and 6
.ifdef SPR64                      ; for a build with 64 entries: fewer of each
S_EXPL   = 7
NEXPL    = 6
NEBUL    = 24
NSHOT    = 6
NENEMY   = 18
.else
S_EXPL   = 8
NEXPL    = 8
NEBUL    = 32
NSHOT    = 7
NENEMY   = 20
.endif
S_EBUL   = S_EXPL + NEXPL
S_PLAYER = S_EBUL + NEBUL
S_SHOT   = S_PLAYER + 1
S_ENEMY  = S_SHOT + NSHOT
S_BOSS_L = S_ENEMY + NENEMY
S_BOSS_R = S_BOSS_L + 1
NSPR     = S_BOSS_R + 1         ; 78, or 64

G_PLAYER = %0001                ; collision groups
G_EBUL   = %0010
G_ENEMY  = %0100
G_SHOT   = %1000

JOY_UP    = 1                   ; the stick, a 1 for each direction held
JOY_DOWN  = 2
JOY_LEFT  = 4
JOY_RIGHT = 8
JOY_FIRE  = 16

ST_PLAY  = 0                    ; game states
ST_CLEAR = 1
ST_OVER  = 2

WIDTH    = 384                  ; the widened window
PSPEED   = 3                    ; the ship, pixels a frame
PXMAX    = WIDTH - 32
PYMIN    = 16
EXTRA_AT = $02                  ; an extra ship every 20,000 points (BCD, in ten thousands)
INV_TIME = 130                  ; frames after a hit: gone, then blinking
INV_HIDE = 90                   ; gone while the count is this or more
SHOT_GAP = 7                    ; frames between shots
SHOT_SPEED = 8

; --- zero page ------------------------------------------------------------
ptr     = $20                   ; a sprite table entry
pp      = $22                   ; text, path
wv      = $24                   ; the wave script
gp      = $26                   ; a glyph
t0      = $28                   ; scratch
t1      = $29
bx      = $2A                   ; a new bullet: where, and how fast
by      = $2C
bvx     = $2E
bvy     = $30
ex      = $32                   ; a new explosion's centre
ey      = $34
adx     = $36                   ; aim: |dx|, |dy|
ady     = $38
px      = $3A                   ; the ship
py      = $3C
frame   = $3D
joy     = $3E
den     = $3F

; A 64x8 text sprite in the table: x, the pattern, y from `hy'; on.
.macro HUDENT slot, xpos, pat
        lda #<(xpos)
        sta SPRTAB + (slot) * 8 + VICX_S_XL
        lda #(>(xpos)) | VICX_SW_64 | VICX_SH_8
        sta SPRTAB + (slot) * 8 + VICX_S_XH
        lda hy
        sta SPRTAB + (slot) * 8 + VICX_S_YL
        lda hy + 1
        ora #VICX_S_ON
        sta SPRTAB + (slot) * 8 + VICX_S_YH
        lda #<((pat) / 32)
        sta SPRTAB + (slot) * 8 + VICX_S_PAT
        lda #>((pat) / 32)
        sta SPRTAB + (slot) * 8 + VICX_S_PAT + 1
.endmacro

.code
main:
        lda #0
        sta $D020
        sta $D021
        sta $DC02                       ; CIA 1 port A all inputs: the joystick in port 2
        sta VICX_CTRL
        ldx #0                          ; an empty text screen
:       lda #$20
        sta $0400,x
        sta $0500,x
        sta $0600,x
        sta $06E8,x
        inx
        bne :-
        ldx #24                         ; the SID silent, volume up
        lda #0
:       sta $D400,x
        dex
        bpl :-
        lda #$0F
        sta $D418

        lda VICX_CAP_SPR                ; enough sprite entries? (0: 256)
        beq :+
        cmp #NSPR
        bcs :+
        ldx #<msg_nospr
        ldy #>msg_nospr
        jmp demo_fail
:
        ; what this build has of v2: no badlines (X8) and the maths unit (X6)
        lda #0
        sta has_math
        sta ctrl_x8
.ifndef SHOOT_V1
        lda VICX_CAP_FEAT
        bpl @v1                         ; bit 7: CAP_FEAT2 is there
        lda VICX_CAP_FEAT2
        and #VICX_FEAT2_NOBADL
        beq :+
        lda #VICX_CTRL_NOBADL
        sta ctrl_x8
:       lda VICX_CAP_FEAT2
        and #VICX_FEAT2_MATH
        sta has_math
@v1:
.endif

        ; the whole visible frame.  PAL: 35 lines above the 200 and 37 below.
        ; NTSC: 12 above and 11 below.  The frame ends 12 lines below (as
        ; wide.s found), but the HDL engine publishes the collision list at
        ; the start of the line after the window's last, and with 12 there
        ; is no such line: on a 60 Hz board nothing ever collided.
        ldx #35
        ldy #37
        lda #<272
        sta scr_h
        lda #>272
        sta scr_h + 1
        lda $02A6
        bne :+
        ldx #12
        ldy #11
        lda #<223
        sta scr_h
        lda #>223
        sta scr_h + 1
:       VICX_P0_SET VICX_WIDE_LEFT, VICX_STEP_1
        lda #32
        sta VICX_P0_DATA                ; left
        sta VICX_P0_DATA                ; right
        stx VICX_P0_DATA                ; top
        sty VICX_P0_DATA                ; bottom
        VICX_P0_SET VICX_ORDER, VICX_STEP_0
        lda #ORDER
        sta VICX_P0_DATA
        sec                             ; the ship's lowest position, the bottom text row
        lda scr_h
        sbc #36
        sta pymax
        sec
        lda scr_h
        sbc #12
        sta ybot
        lda scr_h + 1
        sbc #0
        sta ybot + 1

        ; artwork: XRAM -> VRAM and the palette (the ground comes with its level)
        lda #<assets
        sta pp
        lda #>assets
        sta pp + 1
        lda #(assets_end - assets) / 8
        sta t0
        lda #VICX_DMA_SRC_XRAM | VICX_DMA_DST_VRAM
        jsr load_tab
        SET_PAL HUD_BG, 10, 14, 44
        SET_PAL HUD_FG, 255, 255, 255
        LAYER_SET VICX_LAYER1, VICX_LMODE_TILE8 | VICX_LMODE_TILE16, VICX_MAP_W32 | VICX_MAP_H256, GND_MAP_V, GND_TILES_V, 0, 0, 0, 0
        LAYER_SET VICX_LAYER0, VICX_LMODE_TILE4, VICX_MAP_W64 | VICX_MAP_H64, CLD_MAP_V, CLD_TILES_V, 0, 0, 0, 0

        ; text: the character ROM's first 64 characters, then the patterns
        lda $01
        pha
        lda #$33                        ; character ROM in, I/O out
        sta $01
        ldx #0
:       lda $D000,x
        sta CHARS,x
        lda $D100,x
        sta CHARS + $100,x
        inx
        bne :-
        pla
        sta $01
        VICX_P0_SET DIGITS_V, VICX_STEP_1       ; 0-9 and a blank, one after another
        lda #<txt_digits
        sta pp
        lda #>txt_digits
        sta pp + 1
        lda #1
        sta nchr
        lda #$A0                        ; here a space is solid: it wipes a digit
        sta space
@digit: jsr render
        inc pp
        bne :+
        inc pp + 1
:       lda pp
        cmp #<(txt_digits + 11)
        bne @digit
        lda #$20                        ; in the sprites it is a gap
        sta space
        VICX_P0_SET HUD_V, VICX_STEP_1  ; the eleven 64x8 patterns, one after another
        lda #<txt_hud
        sta pp
        lda #>txt_hud
        sta pp + 1
        lda #8
        sta nchr
:       jsr render
        clc
        lda pp
        adc #8
        sta pp
        bcc :+
        inc pp + 1
:       lda pp
        cmp #<(txt_hud + 11 * 8)
        bne :--

        ; the sprite table: all off, 8-bit patterns, each entry's hit mask
        DMA_DESC 0, VICX_DMA_FILL, VICX_DMA_DST_VRAM, 0, VICX_SPRITES, 1024, 0, 0, 0, 0, 0, VICX_DMA_NONE
        lda #0
        sta VICX_DMA_CMD
        DMA_WAIT
        ldx #0
        txa
:       sta SPRTAB,x
        sta SPRTAB + $100,x
        sta SPRTAB + NSPR * 8 - $100,x
        inx
        bne :-
        ldx #NSPR - 1
@ent:   lda tab_lo,x
        sta ptr
        lda tab_hi,x
        sta ptr + 1
        ldy #VICX_S_ATTR
        lda #VICX_S_8BIT
        sta (ptr),y
        iny
        lda hit_tab,x
        sta (ptr),y
        lda #0
        sta ST,x
        dex
        bpl @ent

        ; what never changes in an entry of each kind
        ldx #S_EXPL
:       lda #VICX_SW_32 | VICX_SH_32
        sta SZ,x
        lda #VICX_S_ON
        sta FL,x
        inx
        cpx #S_EXPL + NEXPL
        bne :-
:       lda #VICX_SW_8 | VICX_SH_8      ; X = S_EBUL
        sta SZ,x
        lda #VICX_S_ON | (G_EBUL << 4)
        sta FL,x
        lda #>(P_BULLET / 32)
        sta PH,x
        inx
        cpx #S_EBUL + NEBUL
        bne :-
        lda #VICX_S_ON | (G_PLAYER << 4)        ; X = S_PLAYER
        sta FL,x
        inx
:       lda #VICX_SW_16 | VICX_SH_16
        sta SZ,x
        lda #VICX_S_ON | (G_SHOT << 4)
        sta FL,x
        lda #<(P_SHOT / 32)
        sta PL,x
        lda #>(P_SHOT / 32)
        sta PH,x
        inx
        cpx #S_SHOT + NSHOT
        bne :-
:       lda #VICX_S_ON | (G_ENEMY << 4) ; X = S_ENEMY
        sta FL,x
        inx
        cpx #NSPR
        bne :-
        lda #K_BOSS                     ; the mirrored half
        sta KIND + S_BOSS_R
        lda #VICX_SW_64 | VICX_SH_64 | VICX_S_FLIPX
        sta SZ + S_BOSS_R
        lda #<(BOSS_V / 32)
        sta PL + S_BOSS_R
        lda #>(BOSS_V / 32)
        sta PH + S_BOSS_R

        ; the text sprites: score top left, frame rate top right, ships and
        ; DEMO at the bottom, the banner in the middle
        lda #4
        sta hy
        lda #0
        sta hy + 1
        HUDENT 0, 8, HUD_V
        HUDENT 1, 72, HUD_V + 512
        HUDENT S_FPS, WIDTH - 56, HUD_V + 2 * 512
        lda #96
        sta hy
        HUDENT S_BANNER, 128, BAN_V
        HUDENT S_BANNER + 1, 192, BAN_V + 512
        lda ybot
        sta hy
        lda ybot + 1
        sta hy + 1
        HUDENT S_SHIPS, 8, HUD_V + 3 * 512
        HUDENT S_DEMO, WIDTH - 72, HUD_V + 4 * 512
        lda ybot + 1
        ora #VICX_S_ON
        sta demo_on

        ; DMA descriptor 1: the sprite table, RAM -> $20400, every frame.
        ; 2: an 8x8 blit from the digit patterns into a 64-wide pattern.
        DMA_DESC 1, VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM, SPRTAB, VICX_SPRITES, NSPR * 8, 0, 0, 0, 0, 0, VICX_DMA_NONE
        DMA_DESC 2, VICX_DMA_COPY, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM | VICX_DMA_2D, DIGITS_V, HUD_V, 8, 8, 8, 64, 0, 0, VICX_DMA_NONE

        lda #0
        sta frame
.ifdef SHOOT_LOAD
        sta load_lost
        sta load_max
        sta load_on
        sta load_ovf
        sta load_ovf + 1
.endif
        sta scr_i
        sta scr_n
        ldx #7
:       sta CPU_TEXT,x
        dex
        bpl :-
        lda #VICX_CTRL_L0 | VICX_CTRL_L1 | VICX_CTRL_SPR | VICX_CTRL_BGTRANS
        ora ctrl_x8
        sta ctrl_on
        lda #1
        sta auto
        jsr new_game

loop:
        lda VICX_FRAME                  ; the next frame: the engine has just
:       cmp VICX_FRAME                  ; latched the table sent last time
        beq :-
.ifdef SHOOT_LOAD
        jsr load_frames
.endif
        jsr scroll
        jsr collisions
        jsr state_run
        jsr player
        jsr shots
        jsr waves_run
        jsr enemies
        jsr bullets
        jsr explosions
        jsr hud
        jsr sound
        DMA_WAIT                        ; (a digit blit may still be running)
        lda #1                          ; the new table, for the next frame
        sta VICX_DMA_CMD
.ifdef SHOOT_LOAD
        jsr load_line
.endif
        jsr cpu_end
        jmp loop

.ifdef SHOOT_LOAD
; Test build: how long the busiest frame's work took.  When the last level is
; over, VICE's debug cartridge ($D7FF, -debugcart) ends the run with the
; result as its exit code: the highest raster line a frame's work ended on,
; halved (PAL 156 = a whole frame); or, if work ever ran into the next
; frame, 200 + the number of frames lost (up to 55).  load_ovf counts the
; frames in which a line had more sprites than the engine draws (on a
; board, read it and load_max from RAM; shooter.lbl has their addresses).
load_frames:
        lda VICX_FRAME
        tax
        sec
        sbc load_f
        stx load_f
        ldy load_on                     ; (the first step only notes FRAME)
        beq :++
        cmp #2
        bcc :+
        lda load_lost
        cmp #55
        bcs :+
        inc load_lost
:       rts
:       inc load_on
        rts

load_line:
        PEEK_AT VICX_SPRSTAT            ; frames in which a line dropped sprites
        and #VICX_SPRSTAT_OVERFLOW
        beq :+
        inc load_ovf
        bne :+
        inc load_ovf + 1
:       lda $D011
        asl
        lda $D012
        ror
        cmp load_max
        bcc :+
        sta load_max
:       lda level                       ; in the last level:
        cmp #NLEVELS - 1
        bne :+
  .if SHOOT_LOAD = 3                    ; nothing dies: stop at the boss's 40th turn
        lda bphase
        cmp #40
        bne :+
  .else
        lda state
        cmp #ST_CLEAR
        bne :+
        lda state_t
        cmp #200
        bne :+
  .endif
  .if SHOOT_LOAD <> 2                   ; (=2: the line whatever was lost)
        lda load_lost
        beq @line
        clc
        adc #200
        sta $D7FF
  .endif
@line:  lda load_max
        sta $D7FF
:       rts
.endif

; --- a new game -----------------------------------------------------------

new_game:
        lda #0
        sta score
        sta score + 1
        sta score + 2
        lda #3
        sta lives
        lda #EXTRA_AT
        sta next_ext
        lda #$FF                        ; draw every digit again
        ldx #8
:       sta shown,x
        dex
        bpl :-
.ifdef SHOOT_LEVEL
        lda #SHOOT_LEVEL - 1
.else
        lda #0
.endif
        sta level

; Level `level' (0 the first) starts: its ground and wave script from XRAM,
; its numbers, everything off, the ground at the bottom of its map.
start_level:
        lda #0
        sta VICX_CTRL                   ; nothing shows while the ground changes
        sta state
        sta state_t
        sta inv
        sta cool
        sta gstop
        sta wv_t
        sta bphase
        sta cy
        sta cy + 1
        sta snd_t1
        sta snd_t2
        sta snd_t3
        ldx #S_EXPL                     ; every object off
:       jsr kill
        inx
        cpx #NSPR
        bne :-
        lda level                       ; 32 bytes of lv_assets a level: three
        asl                             ; transfers to VRAM, one to RAM
        asl
        asl
        asl
        asl
        clc
        adc #<lv_assets
        sta pp
        lda #>lv_assets
        adc #0
        sta pp + 1
        lda #3
        sta t0
        lda #VICX_DMA_SRC_XRAM | VICX_DMA_DST_VRAM
        jsr load_tab
        lda #1
        sta t0
        lda #VICX_DMA_SRC_XRAM | VICX_DMA_DST_C64
        jsr load_tab
        lda level                       ; how often each kind fires here, and
        asl                             ; what the last enemy takes
        asl
        tay
        ldx #0
:       lda lv_fire,y
        sta kf,x
        lda k_hp,x
        sta khp,x
        iny
        inx
        cpx #4
        bne :-
        ldx level
        lda lv_bosshp,x
        sta khp + K_BOSS
        sec                             ; the ground starts at the bottom of its map
        lda #<4096
        sbc scr_h
        sta gy
        lda #>4096
        sbc scr_h + 1
        sta gy + 1
        lda #<((WIDTH - 32) / 2)
        sta px
        sta tgt
        lda #0
        sta px + 1
        sta tgt + 1
        lda pymax
        sta py
        lda #<WAVES_RAM
        sta wv
        lda #>WAVES_RAM
        sta wv + 1
        lda #S_EBUL
        sta ebul_next
        lda #S_EXPL
        sta expl_next
        lda ctrl_on
        sta VICX_CTRL
        ldx level                       ; "LEVEL n", for three seconds
        inx
        txa
        ldy #9
        jsr blit
        lda #150
        sta ban_t
        lda #1
        jmp banner

; Copy from XRAM with DMA, by a table at (pp): t0 entries of source,
; destination (3 bytes each) and length; A = the descriptor's flags.
load_tab:
        sta t1
ltab_next:
        VICX_P0_SET VICX_DMADESC, VICX_STEP_1
        lda #VICX_DMA_COPY
        sta VICX_P0_DATA
        lda t1
        sta VICX_P0_DATA
        ldy #0
ltab_addr:
        lda (pp),y
        sta VICX_P0_DATA
        iny
        lda (pp),y
        sta VICX_P0_DATA
        iny
        lda (pp),y
        sta VICX_P0_DATA
        iny
        lda #0
        sta VICX_P0_DATA
        cpy #6
        bne ltab_addr
        lda (pp),y                      ; length
        sta VICX_P0_DATA
        iny
        lda (pp),y
        sta VICX_P0_DATA
        lda #0                          ; not 2D, no fill
        ldx #8
ltab_zero:
        sta VICX_P0_DATA
        dex
        bne ltab_zero
        lda #VICX_DMA_NONE
        sta VICX_P0_DATA
        lda #0
        sta VICX_DMA_CMD
ltab_wait:
        lda VICX_DMA_CMD
        bmi ltab_wait
        clc
        lda pp
        adc #8
        sta pp
        bcc :+
        inc pp + 1
:       dec t0
        bne ltab_next
        rts

; Enemies and their bullets off (not the end-of-level enemy): after a ship
; is lost, so the next one starts in the clear.
clear_field:
        ldx #S_EBUL
:       jsr kill
        inx
        cpx #S_EBUL + NEBUL
        bne :-
        ldx #S_ENEMY
:       jsr kill
        inx
        cpx #S_ENEMY + NENEMY
        bne :-
        rts

; An extra ship each time the score passes another 20,000 (nine at most;
; not while the demo plays).  Keeps X and Y.
extra_ship:
        lda auto
        bne @out
        lda score + 2
        cmp next_ext
        bcc @out
        sed
        clc
        lda next_ext
        adc #EXTRA_AT
        cld
        bcc :+
        lda #$FF                        ; past 980,000: no more
:       sta next_ext
        lda lives
        cmp #9
        bcs @out
        inc lives
        jmp sfx_extra
@out:   rts

; --- scrolling --------------------------------------------------------------
; The ground one pixel a frame until its map's top row is at the top of the
; window, the clouds two; and both sideways with the ship: the ground 3/8 of
; the ship's x (0-128, the map is 512 wide), the clouds half of it.

scroll:
        lda gstop
        bne @clouds
        lda gy
        bne :+
        dec gy + 1
:       dec gy
        lda gy
        ora gy + 1
        bne @clouds
        inc gstop
@clouds:
        sec
        lda cy
        sbc #2
        sta cy
        bcs :+
        dec cy + 1
:       lda px + 1
        lsr
        lda px
        ror
        sta t0                          ; x / 2
        lsr
        sta t1                          ; x / 4
        lsr
        clc
        adc t1
        cmp #129
        bcc :+
        lda #128
:       tax
        VICX_P0_SET VICX_LAYER1 + VICX_L_SCROLLX, VICX_STEP_1
        stx VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        lda gy
        sta VICX_P0_DATA
        lda gy + 1
        sta VICX_P0_DATA
        VICX_P0_SET VICX_LAYER0 + VICX_L_SCROLLX, VICX_STEP_1
        lda t0
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        lda cy
        sta VICX_P0_DATA
        lda cy + 1
        and #$0F
        sta VICX_P0_DATA
        rts

; --- collisions -------------------------------------------------------------
; The list at $20900: a count, then pairs of entries, the lower one first.

collisions:
        VICX_P0_SET VICX_COLLIST, VICX_STEP_1
        lda VICX_P0_DATA
        bne :+
        rts
:       sta ccount
@pair:  ldx VICX_P0_DATA
        ldy VICX_P0_DATA
        sty hit_b
        cpy #S_PLAYER
        beq @bullet
        cpx #S_PLAYER
        beq @ram
        cpx #S_SHOT                     ; a shot and an enemy
        bcc @next
        cpy #S_ENEMY
        bcc @next
        lda ST,x
        beq @next
        lda AGE,x
        cmp #2
        bcc @next
        lda ST,y
        beq @next
        lda AGE,y
        cmp #2
        bcc @next
        jsr kill
        ldx hit_b
        lda #1
        jsr damage
        jmp @next
@bullet:
        cpx #S_EBUL                     ; an enemy bullet and the ship
        bcc @next
        lda ST,x
        beq @next
        lda AGE,x
        cmp #2
        bcc @next
        lda inv
        bne @next
        jsr kill
        jsr player_hit
        jmp @next
@ram:   lda ST,y                        ; the ship and an enemy
        beq @next
        lda AGE,y
        cmp #2
        bcc @next
        lda inv
        bne @next
        ldx hit_b
        lda #4
        jsr damage
        jsr player_hit
@next:  dec ccount
        bne @pair
        rts

; Take A off the hit points of the enemy in entry X; at 0 it blows up.
damage:
        sta t0
        cpx #S_BOSS_R
        bne :+
        ldx #S_BOSS_L
:       lda ST,x
        beq @out
        sec
        lda HP,x
        sbc t0
        sta HP,x
        beq @dead
        bcc @dead
@out:   rts
@dead:  ldy KIND,x
        sed                             ; the score, in BCD
        clc
        lda score
        adc k_sclo,y
        sta score
        lda score + 1
        adc k_schi,y
        sta score + 1
        lda score + 2
        adc #0
        sta score + 2
        cld
        jsr extra_ship
        clc                             ; an explosion on its centre
        lda XL,x
        adc k_hx,y
        sta ex
        lda XH,x
        adc #0
        sta ex + 1
        clc
        lda YL,x
        adc k_hy,y
        sta ey
        lda YH,x
        adc #0
        sta ey + 1
        jsr spawn_expl
        jsr sfx_boom
        jsr kill
        cpx #S_BOSS_L
        bne @out
        inx                             ; the end-of-level enemy: both halves,
        jsr kill                        ; then more explosions (state_run)
        lda ex
        sta bcx
        lda ex + 1
        sta bcx + 1
        lda ey
        sta bcy
        lda ey + 1
        sta bcy + 1
        lda #ST_CLEAR
        sta state
        lda #0
        sta state_t
        rts

; The ship is hit: an explosion, a pause, and (when a person plays) the
; enemies and bullets go and there is a ship less; the last one ends the game.
player_hit:
        lda inv
        ora state
        bne @out
        clc
        lda px
        adc #16
        sta ex
        lda px + 1
        adc #0
        sta ex + 1
        clc
        lda py
        adc #16
        sta ey
        lda #0
        adc #0
        sta ey + 1
        jsr spawn_expl
        jsr sfx_hurt
        lda #INV_TIME
        sta inv
        lda auto
        bne @out
        jsr clear_field
        dec lives
        bne @out
        lda #ST_OVER
        sta state
        lda #0
        sta state_t
        sta ban_t
        lda #3
        jmp banner
@out:   rts

; --- the game's state, banners ----------------------------------------------

state_run:
        inc frame
        lda ban_t                       ; the title goes away by itself
        beq :+
        dec ban_t
        bne :+
        lda #0
        jsr banner
:       lda state
        bne :+
@out:   rts
:       inc state_t
        cmp #ST_CLEAR
        bne @over
        lda state_t
        cmp #64
        bcs @clear
        and #7                          ; the first second: eight more explosions
        bne @out
        lda state_t
        lsr
        lsr
        lsr
        tay
        ldx #0
        lda blast_dx,y
        bpl :+
        dex
:       clc
        adc bcx
        sta ex
        txa
        adc bcx + 1
        sta ex + 1
        ldx #0
        lda blast_dy,y
        bpl :+
        dex
:       clc
        adc bcy
        sta ey
        txa
        adc bcy + 1
        sta ey + 1
        jsr spawn_expl
        jmp sfx_boom
@clear: cmp #70
        bne :+
        lda #2
        jmp banner
:       cmp #255                        ; five seconds, then the next level
        bne @out                        ; (after the last, the first again)
        inc level
        lda level
        cmp #NLEVELS
        bcc :+
        lda #0
        sta level
:       jmp start_level
@over:  lda state_t
        cmp #250
        bne @out
        lda #1                          ; back to the demo
        sta auto
        jmp new_game

; Show banner A (1 the level, 2 stage clear, 3 game over), or none (0).
banner:
        tax
        bne :+
        sta SPRTAB + S_BANNER * 8 + VICX_S_YH
        sta SPRTAB + S_BANNER * 8 + 8 + VICX_S_YH
        rts
:       lda ban_l0 - 1,x
        sta SPRTAB + S_BANNER * 8 + VICX_S_PAT
        lda ban_h0 - 1,x
        sta SPRTAB + S_BANNER * 8 + VICX_S_PAT + 1
        lda ban_l1 - 1,x
        sta SPRTAB + S_BANNER * 8 + 8 + VICX_S_PAT
        lda ban_h1 - 1,x
        sta SPRTAB + S_BANNER * 8 + 8 + VICX_S_PAT + 1
        lda #VICX_S_ON
        sta SPRTAB + S_BANNER * 8 + VICX_S_YH
        sta SPRTAB + S_BANNER * 8 + 8 + VICX_S_YH
        rts

; --- the ship ---------------------------------------------------------------

player:
        jsr input
        lda state
        cmp #ST_OVER
        bne :+
        lda #0
        sta joy
:       lda joy
        and #JOY_LEFT
        beq @nl
        sec
        lda px
        sbc #PSPEED
        sta px
        lda px + 1
        sbc #0
        sta px + 1
        bcs @nl
        lda #0
        sta px
        sta px + 1
@nl:    lda joy
        and #JOY_RIGHT
        beq @nr
        clc
        lda px
        adc #PSPEED
        sta px
        lda px + 1
        adc #0
        sta px + 1
        beq @nr
        lda px
        cmp #<PXMAX
        bcc @nr
        lda #<PXMAX
        sta px
@nr:    lda joy
        and #JOY_UP
        beq @nu
        sec
        lda py
        sbc #PSPEED
        bcc :+
        cmp #PYMIN
        bcs :++
:       lda #PYMIN
:       sta py
@nu:    lda joy
        and #JOY_DOWN
        beq @nd
        clc
        lda py
        adc #PSPEED
        bcs :+
        cmp pymax
        bcc :++
:       lda pymax
:       sta py
@nd:    lda cool                        ; a shot every SHOT_GAP frames while fire is held
        beq :+
        dec cool
        bne @nofire
:       lda joy
        and #JOY_FIRE
        beq @nofire
        lda inv
        cmp #INV_HIDE
        bcs @nofire
        lda state
        bne @nofire
        jsr fire_shot
        lda #SHOT_GAP
        sta cool
@nofire:
        ldx #S_PLAYER
        lda px
        sta XL,x
        lda px + 1
        sta XH,x
        lda py
        sta YL,x
        lda #0
        sta YH,x
        lda #>(P_SHIP / 32)             ; level, or banking into a turn
        sta PH,x
        ldy #VICX_SW_32 | VICX_SH_32
        lda joy
        and #JOY_LEFT | JOY_RIGHT
        beq @level
        cmp #JOY_LEFT | JOY_RIGHT
        beq @level
        cmp #JOY_RIGHT
        bne :+
        ldy #VICX_SW_32 | VICX_SH_32 | VICX_S_FLIPX
:       lda #>(P_BANK / 32)
        sta PH,x
        lda #<(P_BANK / 32)
        bne :+
@level: lda #<(P_SHIP / 32)
:       sta PL,x
        tya
        sta SZ,x
        lda inv                         ; after a hit: gone, then blinking
        beq @show
        ldy state
        cpy #ST_OVER
        beq @hide
        dec inv
        cmp #INV_HIDE
        bcs @hide
        and #4
        bne @hide
@show:  jmp put_spr
@hide:  jmp hide

fire_shot:
        ldx #S_SHOT
:       lda ST,x
        beq :+
        inx
        cpx #S_SHOT + NSHOT
        bne :-
        rts
:       lda #1
        sta ST,x
        lda #0
        sta AGE,x
        sta YH,x
        clc
        lda px
        adc #8
        sta XL,x
        lda px + 1
        adc #0
        sta XH,x
        sec
        lda py
        sbc #10
        sta YL,x
        jmp sfx_shot

; The stick: the joystick in port 2, a 1 for each direction held, in `joy'.
; While nothing has been pressed the demo plays: it steers under the lowest
; enemy above the ship and holds fire.  The first press starts a new game.
input:
.ifdef SHOOT_SCRIPT
        lda scr_n                       ; test build: a scripted stick
        bne @hold
        ldx scr_i
        lda script,x                    ; frames, then the stick
        beq @have                       ; the end: nothing held from here on
        sta scr_n
        lda script + 1,x
        sta scr_joy
        inx
        inx
        stx scr_i
@hold:  dec scr_n
        lda scr_joy
@have:
.else
        lda $DC00
        eor #$FF
        and #$1F
.endif
        beq @idle
        ldx auto
        beq @idle
        ldx #0                          ; a person plays from here on: a new
        stx auto                        ; game, from the first level
        pha
        jsr new_game
        pla
@idle:  sta joy
        ldx auto
        bne :+
        rts
:       lda frame                       ; every fourth frame: choose the enemy
        and #3
        bne @steer
        lda #<((WIDTH - 32) / 2)        ; none: back to the middle
        sta tgt
        lda #0
        sta tgt + 1
        sta t0                          ; the lowest so far
        ldx #S_ENEMY
@scan:  lda ST,x
        beq @no
        lda YH,x
        bne @no
        lda YL,x
        cmp py
        bcs @no
        cmp t0
        bcc @no
        sta t0
        ldy KIND,x
        clc                             ; its centre, less half the ship
        lda XL,x
        adc k_hx,y
        sta tgt
        lda XH,x
        adc #0
        sta tgt + 1
        sec
        lda tgt
        sbc #16
        sta tgt
        bcs @no
        dec tgt + 1
@no:    inx
        cpx #S_BOSS_L + 1
        bne @scan
@steer: lda #JOY_FIRE
.ifdef SHOOT_LOAD
  .if SHOOT_LOAD = 3                    ; (=3: the demo never fires, so nothing dies)
        lda #0
  .endif
.endif
        sta joy
        sec
        lda tgt
        sbc px
        sta t0
        lda tgt + 1
        sbc px + 1
        bmi @left
        bne @right                      ; 4 or more to the right
        lda t0
        cmp #4
        bcc @done
@right: lda #JOY_FIRE | JOY_RIGHT
        sta joy
@done:  rts
@left:  cmp #$FF                        ; 4 or more to the left
        bne :+
        lda t0
        cmp #$FD
        bcs @done
:       lda #JOY_FIRE | JOY_LEFT
        sta joy
        rts

; --- the ship's shots -------------------------------------------------------

shots:
        ldx #S_SHOT
@loop:  lda ST,x
        beq @next
        lda AGE,x
        cmp #2
        bcs :+
        inc AGE,x
:       sec
        lda YL,x
        sbc #SHOT_SPEED
        sta YL,x
        bcs :+
        dec YH,x
:       lda YH,x
        bpl @put
        lda YL,x
        cmp #$F0
        bcs @put
        jsr kill                        ; above the window
        jmp @next
@put:   jsr put_spr
@next:  inx
        cpx #S_SHOT + NSHOT
        bne @loop
        rts

; --- the wave script ---------------------------------------------------------
; Events of 4 bytes (tables.inc): frames since the event before, kind and
; flags, x (in 2 pixels, from 64 left of the window), path.

waves_run:
        ldy #0
        lda (wv),y
        cmp wv_t
        beq :+
        inc wv_t
@out:   rts
:       iny
        lda (wv),y
        sta ev_kind
        and #$3F
        sta ev_k
        cmp #EV_END
        beq @out                        ; nothing more
        cmp #EV_SCROLL
        bne :+
        lda gstop                       ; wait for the ground to stop
        beq @out
        bne @adv
:       cmp #EV_NOP
        beq @adv
        jsr spawn_enemy
@adv:   clc
        lda wv
        adc #4
        sta wv
        bcc :+
        inc wv + 1
:       lda #0
        sta wv_t
        beq waves_run

spawn_enemy:
        lda ev_k
        cmp #K_BOSS
        bne @find
        ldx #S_BOSS_L
        lda #1
        sta ST + S_BOSS_R
        lda #0
        sta AGE + S_BOSS_R
        beq @init
@find:  ldx #S_ENEMY
:       lda ST,x
        beq @init
        inx
        cpx #S_ENEMY + NENEMY
        bne :-
        rts                             ; no free entry: this one stays away
@init:  lda #1
        sta ST,x
        sta TM,x                        ; its first step reads the path's first piece
        lda #0
        sta AGE,x
        sta XF,x
        sta YF,x
        sta MIR,x
        lda ev_kind
        bpl :+
        inc MIR,x
:       ldy ev_k
        tya
        sta KIND,x
        lda k_size,y
        sta SZ,x
        lda k_plo,y
        sta PL,x
        lda k_phi,y
        sta PH,x
        lda khp,y
        sta HP,x
        lda kf,y                        ; the first shot: half the wait, and a
        lsr                             ; little more for each entry
        sta t0
        txa
        and #7
        asl
        asl
        clc
        adc t0
        sta FT,x
        ldy #2                          ; x
        lda (wv),y
        asl
        sta XL,x
        lda #0
        rol
        sta XH,x
        sec
        lda XL,x
        sbc #64
        sta XL,x
        lda XH,x
        sbc #0
        sta XH,x
        lda ev_kind                     ; y: its own height above the window, or 40
        and #EV_LOW
        beq :+
        lda #40
        sta YL,x
        lda #0
        sta YH,x
        beq @path
:       ldy ev_k
        sec
        lda #0
        sbc k_h,y
        sta YL,x
        lda #$FF
        sta YH,x
@path:  ldy #3
        lda (wv),y
        tay
        lda path_lo,y
        sta PLO,x
        lda path_hi,y
        sta PHI,x
        rts

; --- enemies ------------------------------------------------------------------

enemies:
        ldx #S_ENEMY
@loop:  lda ST,x
        bne :+
        jmp @next
:       lda AGE,x
        cmp #2
        bcs :+
        inc AGE,x
:       dec TM,x
        bne @move
        jsr path_next
        bcc @move
        jmp @next                       ; the path ended: gone
@move:  jsr move
        lda FT,x
        beq @nofire
        dec FT,x
        bne @nofire
        ldy KIND,x
        lda kf,y
        sta FT,x
        jsr enemy_fire
@nofire:
        lda KIND,x
        bne @put
        lda frame                       ; the gnat turns: two frames
        and #8
        clc
        adc #<(P_GNAT / 32)
        sta PL,x
@put:   jsr put_spr
        cpx #S_BOSS_L
        bne @next
        clc                             ; the other half, 64 to the right
        lda XL,x
        adc #64
        sta XL + 1,x
        lda XH,x
        adc #0
        sta XH + 1,x
        lda YL,x
        sta YL + 1,x
        lda YH,x
        sta YH + 1,x
        lda AGE,x
        sta AGE + 1,x
        inx
        jsr put_spr
        dex
@next:  inx
        cpx #S_BOSS_L + 1
        beq :+
        jmp @loop
:       rts

; The next piece of entry X's path: frames, vx, vy (8.8).  A frames byte of 0
; is followed by the address to go on from, or 0: the enemy is removed, and
; the carry is set.
path_next:
        lda PLO,x
        sta pp
        lda PHI,x
        sta pp + 1
@read:  ldy #0
        lda (pp),y
        bne @piece
        iny
        lda (pp),y
        pha
        iny
        lda (pp),y
        bne :+
        pla
        jsr kill
        sec
        rts
:       sta pp + 1
        pla
        sta pp
        jmp @read
@piece: sta TM,x
        iny
        lda (pp),y
        sta VXL,x
        iny
        lda (pp),y
        sta VXH,x
        iny
        lda (pp),y
        sta VYL,x
        iny
        lda (pp),y
        sta VYH,x
        lda MIR,x
        beq :+
        sec                             ; mirrored: the other way across
        lda #0
        sbc VXL,x
        sta VXL,x
        lda #0
        sbc VXH,x
        sta VXH,x
:       ldy #0
        lda VXH,x
        bpl :+
        dey
:       tya
        sta VXS,x
        ldy #0
        lda VYH,x
        bpl :+
        dey
:       tya
        sta VYS,x
        clc
        lda pp
        adc #5
        sta PLO,x
        lda pp + 1
        adc #0
        sta PHI,x
        clc
        rts

; Entry X moves by its velocity: positions 16.8, velocities 8.8 and a sign byte.
move:
        clc
        lda XF,x
        adc VXL,x
        sta XF,x
        lda XL,x
        adc VXH,x
        sta XL,x
        lda XH,x
        adc VXS,x
        sta XH,x
        clc
        lda YF,x
        adc VYL,x
        sta YF,x
        lda YL,x
        adc VYH,x
        sta YL,x
        lda YH,x
        adc VYS,x
        sta YH,x
        rts

; Enemy X fires, if it is in the window and the game is on: one bullet at the
; ship, or the end-of-level enemy's turn: three spread out, or one from each
; gun mount at the ship.
enemy_fire:
        lda state
        bne @out
        lda YH,x
        bne @out
        ldy KIND,x
        clc                             ; from its centre (the bullet is 8 wide)
        lda XL,x
        adc k_hx,y
        sta bx
        lda XH,x
        adc #0
        sta bx + 1
        sec
        lda bx
        sbc #4
        sta bx
        bcs :+
        dec bx + 1
:       clc
        lda YL,x
        adc k_hy,y
        sta by
        lda #0
        sta bcol
        adc #0
        sta by + 1
        cpy #K_BOSS
        beq @boss
        jsr aim
        jmp spawn_bullet
@out:   rts
@boss:  inc bphase
        lda bphase
        lsr
        bcs @guns
        lda #4                          ; the other colour
        sta bcol
        ldy #2
:       sty t1
        lda fan_vxl,y
        sta bvx
        lda fan_vxh,y
        sta bvx + 1
        lda fan_vyl,y
        sta bvy
        lda fan_vyh,y
        sta bvy + 1
        jsr spawn_bullet
        ldy t1
        dey
        bpl :-
        rts
@guns:  sec
        lda bx
        sbc #35
        sta bx
        bcs :+
        dec bx + 1
:       jsr aim
        jsr spawn_bullet
        clc
        lda bx
        adc #70
        sta bx
        bcc :+
        inc bx + 1
:       jsr aim
        jmp spawn_bullet

; A bullet at (bx, by) with velocity (bvx, bvy), colour bcol (0 or 4), in the
; next free entry; none if all 32 are flying.  Keeps X.
spawn_bullet:
        stx t0
        ldy #NEBUL
        ldx ebul_next
@find:  lda ST,x
        beq @got
        inx
        cpx #S_EBUL + NEBUL
        bne :+
        ldx #S_EBUL
:       dey
        bne @find
        ldx t0
        rts
@got:   lda #1
        sta ST,x
        lda #0
        sta AGE,x
        sta XF,x
        sta YF,x
        lda bx
        sta XL,x
        lda bx + 1
        sta XH,x
        lda by
        sta YL,x
        lda by + 1
        sta YH,x
        lda bvx
        sta VXL,x
        ldy #0
        lda bvx + 1
        sta VXH,x
        bpl :+
        dey
:       tya
        sta VXS,x
        lda bvy
        sta VYL,x
        ldy #0
        lda bvy + 1
        sta VYH,x
        bpl :+
        dey
:       tya
        sta VYS,x
        lda bcol
        sta BC,x
        inx
        cpx #S_EBUL + NEBUL
        bne :+
        ldx #S_EBUL
:       stx ebul_next
        ldx t0
        rts

; (bvx, bvy) = a velocity from (bx, by) toward the ship's centre: 2 pixels a
; frame along the longer of dx and dy, and 2 * shorter / longer along the
; other.  Keeps X.
aim:
        clc                             ; dx = ship + 12 - bx (centres: 16 - 4)
        lda px
        adc #12
        sta adx
        lda px + 1
        adc #0
        sta adx + 1
        sec
        lda adx
        sbc bx
        sta adx
        lda adx + 1
        sbc bx + 1
        sta adx + 1
        sta sgnx
        bpl :+
        sec
        lda #0
        sbc adx
        sta adx
        lda #0
        sbc adx + 1
        sta adx + 1
:       clc
        lda py
        adc #12
        sta ady
        lda #0
        adc #0
        sta ady + 1
        sec
        lda ady
        sbc by
        sta ady
        lda ady + 1
        sbc by + 1
        sta ady + 1
        sta sgny
        bpl :+
        sec
        lda #0
        sbc ady
        sta ady
        lda #0
        sbc ady + 1
        sta ady + 1
:       lsr adx + 1                     ; halved: both fit a byte
        ror adx
        lsr ady + 1
        ror ady
        lda #0
        sta bvx
        sta bvy
        lda #2
        sta bvx + 1
        sta bvy + 1
        lda adx
        cmp ady
        bcc @steep
        beq @both                       ; (also dx = dy = 0)
        sta den                         ; flatter: vy = 2 * dy / dx
        lda ady
        jsr ratio
        asl
        sta bvy
        lda #0
        rol
        sta bvy + 1
        jmp @both
@steep: lda ady                         ; steeper: vx = 2 * dx / dy
        sta den
        lda adx
        jsr ratio
        asl
        sta bvx
        lda #0
        rol
        sta bvx + 1
@both:  lda sgnx
        bpl :+
        sec
        lda #0
        sbc bvx
        sta bvx
        lda #0
        sbc bvx + 1
        sta bvx + 1
:       lda sgny
        bpl :+
        sec
        lda #0
        sbc bvy
        sta bvy
        lda #0
        sbc bvy + 1
        sta bvy + 1
:       rts

; A = A * 256 / den, for A < den (0-255): the maths unit's unsigned divide
; (X6) where the build has one, else eight steps of shift and subtract.
; Keeps X.
ratio:
        ldy has_math
        beq @soft
        ldy #0
        sty VICX_MATH_AL
        sta VICX_MATH_AH
        lda den
        sta VICX_MATH_BL
        sty VICX_MATH_BH
        lda #VICX_MATH_DIVU
        sta VICX_MATH_OP
:       lda VICX_MATH_OP
        bmi :-
        lda VICX_MATH_QUOT
        rts
@soft:  ldy #8
@step:  asl t1
        asl
        bcs :+
        cmp den
        bcc :++
:       sbc den
        inc t1
:       dey
        bne @step
        lda t1
        rts

; --- enemy bullets ----------------------------------------------------------

bullets:
        lda frame                       ; they pulse: two sizes
        and #4
        lsr
        clc
        adc #<(P_BULLET / 32)
        sta t1
        ldx #S_EBUL
@loop:  lda ST,x
        beq @next
        lda AGE,x
        cmp #2
        bcs :+
        inc AGE,x
:       jsr move
        jsr offscreen
        bcc :+
        jsr kill
        jmp @next
:       clc
        lda t1
        adc BC,x
        sta PL,x
        jsr put_spr
@next:  inx
        cpx #S_EBUL + NEBUL
        bne @loop
        rts

; Carry set when entry X is outside the window by more than 16 pixels (left
; and above), or past its right or bottom edge.
offscreen:
        lda XH,x
        beq @y
        cmp #1
        bne :+
        lda XL,x
        cmp #<WIDTH
        bcs @out
        bcc @y
:       cmp #$FF
        bne @out
        lda XL,x
        cmp #$F0
        bcc @out
@y:     lda YH,x
        bne :+
        lda scr_h + 1                   ; 0-255: inside, unless the window is shorter
        bne @in
        lda YL,x
        cmp scr_h
        bcs @out
@in:    clc
        rts
:       cmp #1
        bne :+
        lda scr_h + 1
        beq @out
        lda YL,x
        cmp scr_h
        bcs @out
        clc
        rts
:       cmp #$FF
        bne @out
        lda YL,x
        cmp #$F0
        bcs @in
@out:   sec
        rts

; --- explosions ---------------------------------------------------------------

; An explosion centred on (ex, ey), in the next entry (the oldest goes if all
; are busy).  Keeps X.
spawn_expl:
        stx t1
        ldx expl_next
        lda #1
        sta ST,x
        lda #0
        sta TM,x
        sec
        lda ex
        sbc #16
        sta XL,x
        lda ex + 1
        sbc #0
        sta XH,x
        sec
        lda ey
        sbc #16
        sta YL,x
        lda ey + 1
        sbc #0
        sta YH,x
        inx
        cpx #S_EXPL + NEXPL
        bne :+
        ldx #S_EXPL
:       stx expl_next
        ldx t1
        rts

explosions:
        ldx #S_EXPL
@loop:  lda ST,x
        beq @next
        lda TM,x                        ; five frames, four game frames each
        lsr
        lsr
        cmp #5
        bcc :+
        jsr kill
        jmp @next
:       asl                             ; a frame is 1 KB: 32 pattern numbers
        asl
        asl
        asl
        asl
        clc
        adc #<(P_EXPL / 32)
        sta PL,x
        lda #>(P_EXPL / 32)
        adc #0
        sta PH,x
        inc TM,x
        inc YL,x                        ; it drifts back with the ground
        bne :+
        inc YH,x
:       jsr put_spr
@next:  inx
        cpx #S_EXPL + NEXPL
        bne @loop
        rts

; --- the sprite table -------------------------------------------------------

; Write entry X's position, size, flags and pattern to the table in RAM.
put_spr:
        lda tab_lo,x
        sta ptr
        lda tab_hi,x
        sta ptr + 1
        ldy #0
        lda XL,x
        sta (ptr),y
        iny
        lda XH,x
        and #3
        ora SZ,x
        sta (ptr),y
        iny
        lda YL,x
        sta (ptr),y
        iny
        lda YH,x
        and #3
        ora FL,x
        sta (ptr),y
        iny
        lda PL,x
        sta (ptr),y
        iny
        lda PH,x
        sta (ptr),y
        rts

; Entry X is free again, and off (kill); or only off (hide).  Keep X.
kill:   lda #0
        sta ST,x
hide:   lda tab_lo,x
        sta ptr
        lda tab_hi,x
        sta ptr + 1
        ldy #VICX_S_YH
        lda #0
        sta (ptr),y
        rts

; --- the text sprites -------------------------------------------------------

hud:    lda #0                          ; DEMO blinks while the demo plays itself
        ldx auto
        beq :+
        lda frame
        and #$20
        beq :+
        lda demo_on
:       sta SPRTAB + S_DEMO * 8 + VICX_S_YH

        lda #2                          ; the score: at most two digits a frame
        sta t0
        ldx #0                          ; from the highest digit
@digit: ldy sc_byte,x
        txa
        lsr                             ; odd: the byte's low digit
        lda score,y
        bcs :+
        lsr
        lsr
        lsr
        lsr
:       and #$0F
        cmp shown,x
        beq @same
        sta shown,x
        stx t1
        ldy t1
        jsr blit
        ldx t1
        dec t0
        beq @ships
@same:  inx
        cpx #6
        bne @digit
@ships: lda lives
        cmp shown + 6
        beq :+
        sta shown + 6
        ldy #6
        jsr blit
:       ldx #1                          ; the frame rate: demo.inc's two digits
@fps:   lda CPU_TEXT + 4,x
        sec
        sbc #$30
        cmp #10
        bcc :+
        lda #10                         ; not a digit: blank
:       cmp shown + 7,x
        beq :+
        sta shown + 7,x
        stx t1
        txa
        clc
        adc #7
        tay
        lda shown + 7,x
        jsr blit
        ldx t1
:       dex
        bpl @fps
        rts

; Blit digit A (0-9, 10 = blank) to place Y (0-5 the score, 6 the ships, 7-8
; the frame rate, 9 the level's banner): descriptor 2 with a new source and destination.
blit:
        pha
        DMA_WAIT
        VICX_P0_SET VICX_DMADESC + 2 * 32 + VICX_D_SRC, VICX_STEP_1
        pla
        tax
        lda dig_lo,x
        sta VICX_P0_DATA
        lda dig_hi,x
        sta VICX_P0_DATA
        lda #^DIGITS_V
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        lda dst_lo,y
        sta VICX_P0_DATA
        lda dst_hi,y
        sta VICX_P0_DATA
        lda #^HUD_V
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        lda #2
        sta VICX_DMA_CMD
        rts

; Draw `nchr' characters of the text at (pp) through port 0 (already at the
; pattern, step 1): an 8-bit pattern nchr * 8 pixels wide and 8 high.  The
; character in `space' is drawn as a gap (colour 0); others on HUD_BG.
render:
        lda #0
        sta t0                          ; row
@row:   ldy #0
@chr:   sty t1
        lda (pp),y
        ldx #HUD_BG
        cmp space
        bne :+
        ldx #0
:       stx rbg
        and #$3F                        ; the glyph's row: CHARS + code * 8 + row
        sta gp
        lda #0
        sta gp + 1
        asl gp
        rol gp + 1
        asl gp
        rol gp + 1
        asl gp
        rol gp + 1
        lda gp
        ora t0
        sta gp
        lda gp + 1
        clc
        adc #>CHARS
        sta gp + 1
        ldy #0
        lda (gp),y
        ldx #8
@bit:   asl
        tay
        lda rbg
        bcc :+
        lda #HUD_FG
:       sta VICX_P0_DATA
        tya
        dex
        bne @bit
        ldy t1
        iny
        cpy nchr
        bne @chr
        inc t0
        lda t0
        cmp #8
        bne @row
        rts

; --- sound: three short SID effects, one a voice ---------------------------------

sfx_shot:                               ; voice 1: a falling pulse
        lda #$38
        sta snd_f1
        sta $D401
        lda #$08
        sta $D403
        lda #$00
        sta $D405
        lda #$90
        sta $D406
        lda #$41
        sta $D404
        lda #4
        sta snd_t1
        rts

sfx_boom:                               ; voice 2: falling noise
        lda #$18
        sta snd_f2
        sta $D408
        lda #$00
        sta $D40C
        lda #$FA
        sta $D40D
        lda #$80
        sta $D40B
        lda #$81
        sta $D40B
        lda #12
        sta snd_t2
        rts

sfx_extra:                              ; voice 3: a high triangle, falling slowly
        lda #$60
        sta snd_f3
        sta $D40F
        lda #$00
        sta $D413
        lda #$F9
        sta $D414
        lda #$10
        sta $D412
        lda #$11
        sta $D412
        lda #30
        sta snd_t3
        lda #$10
        sta snd_w3
        rts

sfx_hurt:                               ; voice 3: low noise, longer
        lda #$80
        sta snd_w3
        lda #$0A
        sta snd_f3
        sta $D40F
        lda #$00
        sta $D413
        lda #$FC
        sta $D414
        lda #$80
        sta $D412
        lda #$81
        sta $D412
        lda #40
        sta snd_t3
        rts

sound:
        lda snd_t1
        beq @v2
        dec snd_t1
        bne :+
        lda #$40
        sta $D404
        bne @v2
:       sec
        lda snd_f1
        sbc #8
        sta snd_f1
        sta $D401
@v2:    lda snd_t2
        beq @v3
        dec snd_t2
        bne :+
        lda #$80
        sta $D40B
        bne @v3
:       dec snd_f2
        lda snd_f2
        sta $D408
@v3:    lda snd_t3
        beq @out
        dec snd_t3
        bne :+
        lda snd_w3                      ; its waveform, gate off
        sta $D412
        rts
:       lda snd_t3
        and #3
        bne @out
        dec snd_f3
        lda snd_f3
        sta $D40F
@out:   rts

.rodata
; the address of each entry in the table in RAM
tab_lo: .repeat NSPR, I
        .byte <(SPRTAB + I * 8)
        .endrepeat
tab_hi: .repeat NSPR, I
        .byte >(SPRTAB + I * 8)
        .endrepeat

; what goes from XRAM to VRAM at the start: source, destination (3 bytes
; each), length; in two parts when it is over 32 KB (a length is 16 bits)
.macro ASSET xsrc, vdst, len
  .if (len) > $8000
        ASSET xsrc, vdst, $8000
        ASSET (xsrc) + $8000, (vdst) + $8000, (len) - $8000
  .else
        .faraddr xsrc, vdst
        .word len
  .endif
.endmacro
assets: ASSET CLD_TILES, CLD_TILES_V, CLD_TILES_LEN
        ASSET CLD_MAP, CLD_MAP_V, CLD_MAP_LEN
        ASSET SPR32, SPR32_V, SPR32_LEN
        ASSET SPR16, SPR16_V, SPR16_LEN
        ASSET SPR8, SPR8_V, SPR8_LEN
        ASSET BOSS, BOSS_V, BOSS_LEN
        ASSET CLD_PAL, VICX_PALETTE + 129 * 4, CLD_PAL_LEN    ; clouds: bank 8
        ASSET SPR32_PAL, VICX_PALETTE + 144 * 4, SPR32_PAL_LEN
        ASSET SPR16_PAL, VICX_PALETTE + 200 * 4, SPR16_PAL_LEN
        ASSET SPR8_PAL, VICX_PALETTE + 216 * 4, SPR8_PAL_LEN
        ASSET BOSS_PAL, VICX_PALETTE + 224 * 4, BOSS_PAL_LEN
assets_end:
; and with each level: its ground's tiles, map and colours (entries 16-127)
; to VRAM, its wave script to RAM; 32 bytes a level
lv_assets:
.repeat NLEVELS, I
        .faraddr .ident(.sprintf("GND%d_TILES", I + 1)), GND_TILES_V
        .word .ident(.sprintf("GND%d_TILES_LEN", I + 1))
        .faraddr .ident(.sprintf("GND%d_MAP", I + 1)), GND_MAP_V
        .word .ident(.sprintf("GND%d_MAP_LEN", I + 1))
        .faraddr .ident(.sprintf("GND%d_PAL", I + 1)), VICX_PALETTE + 16 * 4
        .word .ident(.sprintf("GND%d_PAL_LEN", I + 1))
        .faraddr .ident(.sprintf("WAVES%d", I + 1)), WAVES_RAM
        .word .ident(.sprintf("WAVES%d_LEN", I + 1))
.endrepeat

; +7 of each entry: the groups it hits
hit_tab:
        .res S_EBUL, 0                          ; text, explosions
        .res NEBUL, G_PLAYER                    ; enemy bullets
        .byte G_EBUL | G_ENEMY                  ; the ship
        .res NSHOT, G_ENEMY                     ; its shots
        .res NSPR - S_ENEMY, G_PLAYER | G_SHOT  ; enemies

; enemy kinds, in tables.inc's order: K_GNAT, K_WING, K_POD, K_BOSS
k_size: .byte VICX_SW_16 | VICX_SH_16, VICX_SW_32 | VICX_SH_32, VICX_SW_32 | VICX_SH_32, VICX_SW_64 | VICX_SH_64
k_plo:  .byte <(P_GNAT / 32), <(P_WING / 32), <(P_POD / 32), <(BOSS_V / 32)
k_phi:  .byte >(P_GNAT / 32), >(P_WING / 32), >(P_POD / 32), >(BOSS_V / 32)
k_h:    .byte 16, 32, 32, 64                    ; height
k_hx:   .byte 8, 16, 16, 64                     ; centre (the boss: of both halves)
k_hy:   .byte 8, 16, 16, 40
k_hp:   .byte 1, 3, 8, 0                        ; shots it takes (the boss: lv_bosshp)
k_sclo: .byte $10, $30, $80, $00                ; score, BCD: 10, 30, 80, 5000
k_schi: .byte $00, $00, $00, $50

; the end-of-level enemy's three-way shot: (-0.9, 2.1), (0, 2.3), (0.9, 2.1)
fan_vxl: .byte <(-230), 0, <230
fan_vxh: .byte >(-230), 0, >230
fan_vyl: .byte <538, <589, <538
fan_vyh: .byte >538, >589, >538

; where its last explosions go, from its centre
blast_dx: .byte <(-40), 30, 0, <(-20), 46, <(-52), 12, 0
blast_dy: .byte <(-10), 6, <(-22), 16, <(-6), 8, 20, 0

; banner n's two patterns
ban_l0: .repeat 3, I
        .byte <((BAN_V + I * 1024) / 32)
        .endrepeat
ban_h0: .repeat 3, I
        .byte >((BAN_V + I * 1024) / 32)
        .endrepeat
ban_l1: .repeat 3, I
        .byte <((BAN_V + I * 1024 + 512) / 32)
        .endrepeat
ban_h1: .repeat 3, I
        .byte >((BAN_V + I * 1024 + 512) / 32)
        .endrepeat

; the digit patterns, and where each digit on screen is in the text patterns
dig_lo: .repeat 11, I
        .byte <(DIGITS_V + I * 64)
        .endrepeat
dig_hi: .repeat 11, I
        .byte >(DIGITS_V + I * 64)
        .endrepeat
SC0 = HUD_V + 6 * 8                     ; "SCORE 00" "0000"
SC1 = HUD_V + 512
SHP = HUD_V + 3 * 512 + 6 * 8           ; "SHIPS 3"
FPS = HUD_V + 2 * 512 + 4 * 8           ; "FPS 50"
LVL = BAN_V + 512 + 8                   ; "LEVEL" " 1"
dst_lo: .byte <SC0, <(SC0 + 8), <SC1, <(SC1 + 8), <(SC1 + 16), <(SC1 + 24), <SHP, <FPS, <(FPS + 8), <LVL
dst_hi: .byte >SC0, >(SC0 + 8), >SC1, >(SC1 + 8), >(SC1 + 16), >(SC1 + 24), >SHP, >FPS, >(FPS + 8), >LVL
sc_byte: .byte 2, 2, 1, 1, 0, 0         ; the score byte each digit is in

msg_nospr:
.ifdef SPR64
        .byte "THIS BUILD OF VIC-X HAS FEWER THAN 64", 13
        .byte "SPRITE ENTRIES; THE SHOOTER NEEDS 64.", 0
.else
        .byte "THIS BUILD OF VIC-X HAS FEWER THAN 78", 13
        .byte "SPRITE ENTRIES. USE THE SHOOTER BUILT", 13
        .byte "FOR 64: VICX_DEMO_DEFS=SPR64.", 0
.endif
txt_digits:
        .byte "0123456789 "
txt_hud:
        .byte "SCORE 00"                ; 0, 1: the score
        .byte "0000    "
        .byte "FPS     "                ; 2
        .byte "SHIPS 3 "                ; 3
        .byte "  DEMO  "                ; 4
        .byte "   LEVEL"                ; the banners
        .byte " 1      "
        .byte "   STAGE"
        .byte " CLEAR  "
        .byte "    GAME"
        .byte " OVER   "

.ifdef SHOOT_SCRIPT
; frames, stick; a frames byte of 0 ends it (then nothing is held)
script: .byte 100, 0
        .byte 50, JOY_LEFT | JOY_FIRE
        .byte 110, JOY_RIGHT | JOY_FIRE
        .byte 30, JOY_UP | JOY_FIRE
        .byte 60, JOY_LEFT | JOY_UP
        .byte 200, JOY_FIRE
        .byte 40, JOY_DOWN | JOY_RIGHT | JOY_FIRE
        .byte 0
.endif

.bss
SPRTAB: .res NSPR * 8           ; the sprite table being built

; per entry (objects are entries S_EXPL and up; the same index everywhere)
ST:     .res NSPR               ; 0 = free
AGE:    .res NSPR               ; game steps since it appeared, up to 2
XF:     .res NSPR               ; x: fraction, low, high (signed)
XL:     .res NSPR
XH:     .res NSPR
YF:     .res NSPR
YL:     .res NSPR
YH:     .res NSPR
VXL:    .res NSPR               ; velocity 8.8 and its sign byte
VXH:    .res NSPR
VXS:    .res NSPR
VYL:    .res NSPR
VYH:    .res NSPR
VYS:    .res NSPR
SZ:     .res NSPR               ; +1 of its entry: size and flips
FL:     .res NSPR               ; +3: on, groups
PL:     .res NSPR               ; pattern
PH:     .res NSPR
TM:     .res NSPR               ; frames left of the path's piece; an explosion's age
KIND:   .res NSPR               ; enemies
HP:     .res NSPR
FT:     .res NSPR               ; frames to its next shot
MIR:    .res NSPR               ; path mirrored
PLO:    .res NSPR               ; the path's next piece
PHI:    .res NSPR
BC:     .res NSPR               ; bullets: colour (0 or 4 patterns on)

scr_h:      .res 2              ; the window's height
pymax:      .res 1
ybot:       .res 2              ; the bottom text row
hy:         .res 2
demo_on:    .res 1
ctrl_x8:    .res 1              ; CTRL bit 5 if the build has it
has_math:   .res 1
nchr:       .res 1
space:      .res 1
rbg:        .res 1
auto:       .res 1              ; the demo plays itself
level:      .res 1              ; 0 = the first
next_ext:   .res 1              ; score + 2 at the next extra ship
ctrl_on:    .res 1              ; CTRL while the game shows
kf:         .res 4              ; this level: frames between shots, by kind
khp:        .res 4              ; and hit points
snd_w3:     .res 1              ; voice 3's waveform
state:      .res 1
state_t:    .res 1
ban_t:      .res 1
score:      .res 3              ; BCD, low byte first
lives:      .res 1
shown:      .res 9              ; the digits on screen
inv:        .res 1              ; frames left after a hit
cool:       .res 1              ; frames to the next shot
tgt:        .res 2              ; where the demo steers
gy:         .res 2              ; ground and cloud scroll
gstop:      .res 1
cy:         .res 2
wv_t:       .res 1              ; frames since the last event
ev_kind:    .res 1
ev_k:       .res 1
ebul_next:  .res 1
expl_next:  .res 1
bcol:       .res 1
bphase:     .res 1
sgnx:       .res 1
sgny:       .res 1
ccount:     .res 1
hit_b:      .res 1
bcx:        .res 2              ; where the end-of-level enemy blew up
bcy:        .res 2
snd_t1:     .res 1
snd_t2:     .res 1
snd_t3:     .res 1
snd_f1:     .res 1
snd_f2:     .res 1
snd_f3:     .res 1
load_f:     .res 1              ; SHOOT_LOAD: FRAME at the last step
load_lost:  .res 1
load_on:    .res 1
load_ovf:   .res 2
load_max:   .res 1
scr_i:      .res 1              ; SHOOT_SCRIPT: the scripted stick
scr_n:      .res 1
scr_joy:    .res 1
