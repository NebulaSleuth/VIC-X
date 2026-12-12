; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; shooter.s - Sky Raxor: a vertical shooter in four levels on a 1 MHz 6510.
;
; The whole visible frame is the playfield (the wide window: 384x272 on PAL,
; 384x224 on NTSC).  Layer 1 is the ground, 16x16 tiles in 256 colours, a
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
;    0-7    text: 64x8 sprites whose patterns the blitter fills from a font
;           (scores, ships, frame rate and the banner; or the menu: the
;           title's two halves, its lines, double width, and its cursor);
;           no group
;    8-15   explosions; no group
;   16-43   enemy bullets      group 2, hit group 1
;   44-45   the two ships      group 1, hit groups 2 and 3
;   46-57   their shots        group 4, hit group 3 (6 a ship)
;   58-77   enemies            group 3, hit groups 1 and 4
;   78-79   the end-of-level enemy: one 64x64 pattern, and again mirrored
; A build of VIC-X with fewer entries than 80 needs the demo assembled with
; -D SPR64: 64 entries (5 explosions, 19 bullets, 4 shots a ship).
; so the collision list holds only bullet/ship, ship/enemy and shot/enemy
; pairs, and the entry numbers say which, and whose.  The list is read at the start of
; a frame, for the frame that just ended; that frame showed the table built
; two game steps ago, so an object younger than two steps is left out (its
; entry may have been something else).
;
; A frame: wait for FRAME to change (line 0, where the engine latches the
; sprite table), write the scroll positions, read the collision list, move
; everything and build the next sprite table in RAM, then one DMA transfer
; copies it to $20400.  All text is 8x8 blits (2D DMA) from a font of 64
; glyphs in VRAM, made from the character ROM at the start, into the text
; sprites' patterns: a changed score digit is one blit.  Enemy bullets are
; aimed with a divide: the maths unit's where the build has it, a loop
; otherwise.
;
; Enemies follow paths made of straight pieces (tables.inc, from build.py,
; which also makes each level's wave script: what arrives when, where and on
; which path; it is copied from XRAM to RAM with the level).
;
; The demo plays itself behind a menu on a framed panel: 1 PLAYER, 2 PLAYER,
; LEVEL, VOLUME (either stick up and down, fire to choose; on LEVEL and
; VOLUME left and right set it).  LEVEL is the level a game starts at; the
; demo behind the menu shows it when it changes, and otherwise moves on to
; the next level every half minute; it makes no sound.  The title, SKY
; RAXOR, is a picture (tools/gen_logo.py): two 64x64 sprites side by side,
; 4 bits a pixel in palette bank 7.  The panel is six 64x64 sprites, two
; patterns and their mirror images, in the last text entry and the five
; after it, in front of every object; the explosions that own those five
; move, while the menu shows, to entries the demo does not use (the second
; ship's and four of its shots').  One player uses the joystick in port 2
; or the keys W A S D or the cursor keys and space (1 and 2 choose in the
; menu); with two, both ships fly at once, the second (red wings) on port 1
; or I J K L and return, each with its own score and ships.  Five ships
; each, one more at every
; 10,000 points and for each level cleared; a lost ship takes the enemies and bullets in the window
; with it, so the next one starts in the clear; when no ship is left, GAME
; OVER and the menu again.  The artwork is drawn by tools/gen_shooter.py,
; but for each level's end enemy: four generated pictures (art/raw/,
; prepared by tools/prep_art.py), whose pattern and 24 colours come with
; the level, as do where its core and its guns are.
;
; Test builds: -D SHOOT_SCRIPT plays a scripted joystick in port 2 (the
; hand-played path: the menu, ships lost, GAME OVER; =2 chooses two players,
; =3 turns the volume down, =4 starts at level 3, =5 looks at every level in
; the menu and starts at level 2; with -D SHOOT_VIDEO the demo's pilot flies
; the game and loses no ship, and the script ends at the start of it); -D SHOOT_V1 ignores CAP_FEAT2 (badlines on,
; the divide in software); -D SHOOT_LOAD ends the run after the level with
; the busiest frame's load as VICE's exit code (see load_line);
; -D SHOOT_LEVEL=n starts at level n; -D SHOOT_BOSS starts every level at
; its end, with the end enemy seconds away, and no ship is lost.

NEED_XRAM_MB = 2
NEED_FEAT    = VICX_FEAT_TILES | VICX_FEAT_SPRITES | VICX_FEAT_BLITTER
CPU_TEXT     = $C200                ; demo.inc's "FPS nn" (shown by a sprite)
LD_IN        = $3C00                ; the loader's buffer, above this program
.include "demo.inc"
.include "assets.inc"
.include "tables.inc"

; --- VRAM ---------------------------------------------------------------
GND_TILES_V = $00000            ; ground tiles, 8-bit 16x16 (up to 60 KB)
LOGO_V      = $0F000            ; the menu's title: two 64x64 patterns, 4-bit
GND_MAP_V   = $10000            ; 32 x 256 entries
CLD_TILES_V = $14000            ; cloud tiles, 4-bit 8x8 (up to 8 KB)
FONT_V      = $16000            ; 64 glyphs, 8x8 8-bit, for the text blits
CLD_MAP_V   = $17000            ; 64 x 64 entries
SPR32_V     = $19000            ; eleven 32x32 patterns
BOSS_V      = $1BC00            ; 64x64
SPR16_V     = $1CC00            ; three 16x16 patterns
SPR8_V      = $1CF00            ; four 8x8 patterns
HUD_V       = $1D000            ; seven text patterns, 64x8 (512 bytes) each
PANEL_V     = $1DE00            ; the menu's panel: two 64x64 patterns, to $1FE00
LVL_V       = $1FE00            ; the menu's LEVEL line, one more text pattern
WAVES_RAM   = $C400             ; the level's wave script, in C64 RAM (up to 3 KB)
.repeat NLEVELS, I
  .assert .ident(.sprintf("GND%d_TILES_LEN", I + 1)) <= LOGO_V - GND_TILES_V, error, "ground tiles overrun the title"
  .assert .ident(.sprintf("GND%d_TILES_LEN", I + 1)) < $10000, error, "ground tiles: more than one transfer"
  .assert .ident(.sprintf("GND%d_MAP_LEN", I + 1)) = 32 * 256 * 2, error, "the ground map is not 32 x 256"
  .assert .ident(.sprintf("WAVES%d_LEN", I + 1)) <= $0C00, error, "the wave script is over 3 KB"
.endrepeat
.assert NLEVELS <= 8, error, "level tables are indexed with a byte"
.assert CLD_TILES_LEN <= FONT_V - CLD_TILES_V, error, "cloud tiles overrun the font"
.assert CLD_MAP_LEN = 64 * 64 * 2, error, "the cloud map is not 64 x 64"
.assert SPR32_LEN <= BOSS_V - SPR32_V, error, "32x32 patterns overrun the boss"
.assert BOSS1_LEN <= SPR16_V - BOSS_V, error, "boss pattern too long"
.assert SPR16_LEN <= SPR8_V - SPR16_V, error, "16x16 patterns too long"
.assert SPR8_LEN <= HUD_V - SPR8_V, error, "8x8 patterns too long"
.assert HUD_V + 7 * 512 <= PANEL_V, error, "text patterns overrun the panel"
.assert PANEL_V + 2 * 4096 = LVL_V .and LVL_V + 512 = $20000, error, "the level line's pattern"
.assert PANEL_LEN = 2 * 4096, error, "the panel is not two 64x64 patterns"
.assert LOGO_LEN = 2 * 2048 .and LOGO_V + LOGO_LEN <= GND_MAP_V, error, "the title is not two 4-bit 64x64 patterns"
.assert LOGO_PAL_LEN <= 15 * 4, error, "the title has more than a bank's colours"

P_SHIP   = SPR32_V              ; patterns
P_BANK   = SPR32_V + 1 * 1024
P_WING   = SPR32_V + 2 * 1024
P_POD    = SPR32_V + 3 * 1024
P_EXPL   = SPR32_V + 4 * 1024   ; five frames
P_SHIP2  = SPR32_V + 9 * 1024   ; the second player's
P_BANK2  = SPR32_V + 10 * 1024
P_GNAT   = SPR16_V              ; two frames
P_SHOT   = SPR16_V + 2 * 256
P_BULLET = SPR8_V               ; two colours, two frames each
.assert <(P_GNAT / 32) < 248, error, "the gnat's frames cross a page of pattern numbers"
.assert <(P_BULLET / 32) < 248, error, "the bullets' frames cross a page of pattern numbers"

HUD_BG  = 254                   ; palette entries for the text
HUD_FG  = 255
CHARS   = $C000                 ; screen codes $00-$3F from the character ROM
ORDER   = (3 << VICX_ORDER_SPR) | (2 << VICX_ORDER_L0) | (1 << VICX_ORDER_L1)

; --- sprite entries -------------------------------------------------------
NTEXT    = 8                    ; text entries 0-7 (a game uses 0-6)
NTPAT    = 7                    ; and their patterns at HUD_V
S_BANNER = 5                    ; and 6
S_CURSOR = 6                    ; in the menu
LOGO_BANK = 7                   ; the title's palette bank: entries 113-127
.ifdef SPR64                    ; for a build with 64 entries: fewer of each
NEXPL    = 5
NEBUL    = 19
NSHOT    = 4                    ; a ship
.else
NEXPL    = 8
NEBUL    = 28
NSHOT    = 6
.endif
NENEMY   = 20
S_EXPL   = NTEXT
S_EBUL   = S_EXPL + NEXPL
S_PLAYER = S_EBUL + NEBUL       ; and the second ship
S_SHOT   = S_PLAYER + 2         ; the first ship's, then the second's
S_ENEMY  = S_SHOT + 2 * NSHOT
S_BOSS_L = S_ENEMY + NENEMY
S_BOSS_R = S_BOSS_L + 1
NSPR     = S_BOSS_R + 1         ; 80, or 64

G_PLAYER = %0001                ; collision groups
G_EBUL   = %0010
G_ENEMY  = %0100
G_SHOT   = %1000

JOY_UP    = 1                   ; the stick, a 1 for each direction held
JOY_DOWN  = 2
JOY_LEFT  = 4
JOY_RIGHT = 8
JOY_FIRE  = 16

PL_SHIPS = 12                   ; blit's places: 0-5 and 6-11 the scores, 12 and 13 the ships
PL_FPS   = 14                   ; 14, 15 the frame rate
PL_LEVEL = 16                   ; the level in its banner
NPLACES  = 17

M_GAME   = 0                    ; what the text sprites show
M_MENU   = 1
PANEL_X  = (WIDTH - 192) / 2    ; the menu's panel, 192x128
PANEL_Y  = 36
LOGO_Y   = 42                   ; the title's sprites (its picture is lines 5-58 of them)
FIRE_DX  = 20                   ; the demo fires with its enemy this close to straight ahead
DEMO_TIME = 6                   ; the demo's next level after this many * 256 frames

ST_PLAY  = 0                    ; game states
ST_CLEAR = 1
ST_OVER  = 2

WIDTH    = 384                  ; the widened window
PSPEED   = 3                    ; the ship, pixels a frame
PXMAX    = WIDTH - 32
PYMIN    = 16
START_SHIPS = 5                 ; ships a player starts with
EXTRA_AT = $01                  ; an extra ship every 10,000 points (BCD, in ten thousands)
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
pxl     = $3A                   ; the two ships: x low, x high, y
pxh     = $3C
pyy     = $3E
frame   = $40
joy     = $41                   ; the stick of the ship being moved
den     = $42
tdst    = $43                   ; where the next glyph goes (VRAM, bank of HUD_V)
pl      = $45                   ; the ship being moved
pi      = $46

.code
main:
        lda #0
        sta $D020
        sta $D021
        sta $DC02                       ; CIA 1 ports all inputs: the joysticks
        sta $DC03                       ; (sticks makes port A outputs for the keys)
        lda #9
        sta volume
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
        ; NTSC: 12 above and 12 below, where the frame ends (as wide.s
        ; found).  (Cores from before 2026-12-03 published no collision
        ; list for a window that reached the frame's last line: on those
        ; nothing collides on a 60 Hz machine.)
        ldx #35
        ldy #37
        lda #<272
        sta scr_h
        lda #>272
        sta scr_h + 1
        lda $02A6
        bne :+
        ldx #12
        ldy #12
        lda #<224
        sta scr_h
        lda #>224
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
        VICX_P0_SET FONT_V, VICX_STEP_1 ; the font: glyph 0 a solid blank (it
        lda #HUD_BG                     ; wipes a digit), then screen codes 1-63
        P0_FILL 64                      ; one after another, the space a gap
        lda #<gch
        sta pp
        lda #>gch
        sta pp + 1
        lda #1
        sta nchr
        sta gch
        lda #$20
        sta space
font:   jsr render
        inc gch
        lda gch
        cmp #64
        bne font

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
@ent:   lda ent_lo,x                    ; each object writes its own entry
        sta tab_lo,x
        sta ptr
        lda ent_hi,x
        sta tab_hi,x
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
:       lda tab_lo,x                    ; X = S_EBUL: bullets write their own
        sta ptr                         ; entries (bullets); the pattern's
        lda tab_hi,x                    ; high byte once, here
        sta ptr + 1
        ldy #VICX_S_PAT + 1
        lda #>(P_BULLET / 32)
        sta (ptr),y
        inx
        cpx #S_EBUL + NEBUL
        bne :-
        lda #VICX_S_ON | (G_PLAYER << 4)        ; X = S_PLAYER: both ships
        sta FL,x
        sta FL + 1,x
        inx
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
        cpx #S_SHOT + 2 * NSHOT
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

        ; DMA descriptor 1: the sprite table, RAM -> $20400, every frame.
        ; 2: an 8x8 blit from the font into a 64-wide pattern.
        DMA_DESC 1, VICX_DMA_COPY, VICX_DMA_SRC_C64 | VICX_DMA_DST_VRAM, SPRTAB, VICX_SPRITES, NSPR * 8, 0, 0, 0, 0, 0, VICX_DMA_NONE
        DMA_DESC 2, VICX_DMA_COPY, VICX_DMA_SRC_VRAM | VICX_DMA_DST_VRAM | VICX_DMA_2D, FONT_V, HUD_V, 8, 8, 8, 64, 0, 0, VICX_DMA_NONE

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
        lda #0
        sta jprev
        lda #$FF
        sta ban_req
.ifdef SHOOT_LEVEL
        lda #SHOOT_LEVEL - 1
        sta slevel
        lda #<(SHOOT_LEVEL - 2)
.else
        lda #0
        sta slevel
        lda #$FF                        ; the demo's first level is the one after
.endif
        sta dlevel
        jsr goto_menu

loop:
        lda VICX_FRAME                  ; the next frame: the engine has just
:       cmp VICX_FRAME                  ; latched the table sent last time
        beq :-
.ifdef SHOOT_LOAD
        jsr load_frames
.endif
        jsr scroll
        jsr collisions
        jsr sticks
        jsr menu_run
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
; frame, 200 + the number of frames lost (up to 55; not counting the
; frames a level takes to start).  load_ovf counts the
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
        ldy state_t                     ; (nor do a level's first frames count,
        bne @count                      ; while its ground is copied and its
        ldy ban_t                       ; banner drawn: about four frames)
        cpy #140
        bcs :+
@count: cmp #2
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

; The menu, over a demo of the next level.
goto_menu:
        lda #1
        sta auto
        sta nplayers
        jsr show_menu
        jmp new_game

; A game for A players.
start_game:
        sta nplayers
        lda #0                          ; explosions in their own entries again
        jsr remap
        lda #0
        sta auto
        sta mode                        ; M_GAME
        jsr set_layout
        lda #<txt_game
        sta pp
        lda #>txt_game
        sta pp + 1
        jsr print5
        ; falls into new_game

; Scores and ships for nplayers, and the level: the one chosen in the menu,
; or for the demo the one after its last.
new_game:
        ldx #1
:       lda #0
        sta SC0,x
        sta SC1,x
        sta SC2,x
        sta LIVES,x
        lda #EXTRA_AT
        sta NEXT,x
        dex
        bpl :-
        lda #START_SHIPS
        sta LIVES
        ldx nplayers
        dex
        beq :+
        sta LIVES + 1
:       sta sc_dirty
        lda #$FF                        ; draw every digit again
        ldx #NPLACES - 1
:       sta shown,x
        dex
        bpl :-
        lda #0
        sta dtime
        sta dtime + 1
        lda auto
        beq @game
        ldx dlevel
        inx
        cpx #NLEVELS
        bcc @demo
        ldx #0
@demo:  stx dlevel
        txa
        bpl @set
@game:  lda slevel
@set:   sta level

; Level `level' (0 the first) starts: its ground and wave script from XRAM,
; its numbers, everything off, the ground at the bottom of its map.
start_level:
        lda #0
        sta VICX_CTRL                   ; nothing shows while the ground changes
        sta state
        sta state_t
        sta INV
        sta INV + 1
        sta COOL
        sta COOL + 1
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
        lda level                       ; LV_SIZE (48) bytes of lv_assets a level:
        asl                             ; five transfers to VRAM, one to RAM
        asl
        asl
        asl
        sta t0
        asl
        clc
        adc t0
        clc
        adc #<lv_assets
        sta pp
        lda #>lv_assets
        adc #0
        sta pp + 1
        lda #5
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
        lda k_hy,x
        sta khy,x
        iny
        inx
        cpx #4
        bne :-
        ldx level                       ; its end enemy: the shots it takes, where
        lda lv_bosshp,x                 ; its core is and where its guns are
        sta khp + K_BOSS
        lda lv_bosscy,x
        sta khy + K_BOSS
        lda lv_bossgx,x
        sta bgx
        lda lv_bossgy,x
        sta bgy
        sec                             ; the ground starts at the bottom of its map
        lda #<4096
        sbc scr_h
        sta gy
        lda #>4096
        sbc scr_h + 1
        sta gy + 1
.ifdef SHOOT_BOSS                       ; (the level's end at once: 160 lines to go)
        lda #160
        sta gy
        lda #0
        sta gy + 1
.endif
        lda #<((WIDTH - 32) / 2)        ; one ship in the middle; two side by side
        ldx nplayers
        dex
        beq :+
        lda #112
:       sta pxl
        sta tgt
        lda #240
        sta pxl + 1
        lda #0
        sta pxh
        sta pxh + 1
        sta tgt + 1
        lda pymax
        sta pyy
        sta pyy + 1
        lda #<WAVES_RAM
        sta wv
        lda #>WAVES_RAM
        sta wv + 1
.ifdef SHOOT_BOSS                       ; (and the script from where it waits for the ground)
        ldy #1
@skip:  lda (wv),y
        and #$3F
        cmp #EV_SCROLL
        beq @found
        clc
        lda wv
        adc #4
        sta wv
        bcc @skip
        inc wv + 1
        bne @skip
@found:
.endif
        lda #S_EBUL
        sta ebul_next
        lda #S_EXPL
        sta expl_next
        lda ctrl_on
        sta VICX_CTRL
        lda #150                        ; "LEVEL n", for three seconds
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

; An extra ship for player X each time the score passes another 10,000
; (nine at most; not while the demo plays).  Keeps X and Y.
extra_ship:
        lda auto
        bne @out
        lda SC2,x
        cmp NEXT,x
        bcc @out
        sed
        clc
        lda NEXT,x
        adc #EXTRA_AT
        cld
        bcc :+
        lda #$FF                        ; past 980,000: no more
:       sta NEXT,x
        lda LIVES,x
        cmp #9
        bcs @out
        inc LIVES,x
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
:       lda pxl                         ; the ship's x, or with two ships the
        sta t0                          ; middle between them
        lda pxh
        sta t1
        lda nplayers
        cmp #2
        bcc :+
        clc
        lda t0
        adc pxl + 1
        sta t0
        lda t1
        adc pxh + 1
        lsr
        sta t1
        ror t0
:       lsr t1
        lda t0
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
        cpy #S_PLAYER + 1
        beq @bullet
        cpx #S_PLAYER
        beq @ram
        cpx #S_PLAYER + 1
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
        lda #0                          ; whose shot: the score goes there
        cpx #S_SHOT + NSHOT
        bcc :+
        lda #1
:       sta hitp
        jsr kill
        ldx hit_b
        lda #1
        jsr damage
@next:  dec ccount
        bne @pair
        rts
@bullet:
        cpx #S_EBUL                     ; an enemy bullet and a ship
        bcc @next
        cpx #S_PLAYER
        bcs @next
        lda ST,x
        beq @next
        lda AGE,x
        cmp #2
        bcc @next
        tya
        sec
        sbc #S_PLAYER
        tay
        cpy nplayers                    ; (the second ship's entry may be a
        bcs @next                       ; piece of the menu's panel)
        lda INV,y
        bne @next
        sty hitp
        jsr kill
        jsr player_hit
        jmp @next
@ram:   cpy #S_ENEMY                    ; a ship and an enemy
        bcc @next
        lda ST,y
        beq @next
        lda AGE,y
        cmp #2
        bcc @next
        txa
        sec
        sbc #S_PLAYER
        tax
        cpx nplayers
        bcs @next
        lda INV,x
        bne @next
        stx hitp
        ldx hit_b
        lda #4
        jsr damage
        jsr player_hit
        jmp @next

; Take A off the hit points of the enemy in entry X; at 0 it blows up, and
; player `hitp' scores.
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
@dead:  stx dead_e
        ldy KIND,x
        ldx hitp
        sed                             ; the score, in BCD
        clc
        lda SC0,x
        adc k_sclo,y
        sta SC0,x
        lda SC1,x
        adc k_schi,y
        sta SC1,x
        lda SC2,x
        adc #0
        sta SC2,x
        cld
        inc sc_dirty
        jsr extra_ship
        ldx dead_e
        clc                             ; an explosion on its centre
        lda XL,x
        adc k_hx,y
        sta ex
        lda XH,x
        adc #0
        sta ex + 1
        clc
        lda YL,x
        adc khy,y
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

; Player `hitp''s ship is hit: an explosion, a pause, and (in a game) the
; enemies and bullets go and there is a ship less; when neither player has
; one left the game is over.
player_hit:
        ldx hitp
        lda INV,x
        ora state
        bne @out
        clc
        lda pxl,x
        adc #16
        sta ex
        lda pxh,x
        adc #0
        sta ex + 1
        clc
        lda pyy,x
        adc #16
        sta ey
        lda #0
        adc #0
        sta ey + 1
        jsr spawn_expl
        jsr sfx_hurt
        lda #INV_TIME
        sta INV,x
.if .defined(SHOOT_VIDEO) .or .defined(SHOOT_BOSS)      ; (no ship lost, as in the demo)
        jmp @out
.endif
        lda auto
        bne @out
        jsr clear_field
        ldx hitp
        dec LIVES,x
        lda LIVES
        ora LIVES + 1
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
        jsr banner_do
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
        lda auto                        ; a ship for the level, to each player
        bne @ban                        ; still flying (nine at most)
        ldx #1
@bonus: lda LIVES,x
        beq @nb
        cmp #9
        bcs @nb
        inc LIVES,x
        jsr sfx_extra
@nb:    dex
        bpl @bonus
@ban:   lda #2
        jmp banner
:       cmp #255                        ; five seconds, then the next level
        bne @rts                        ; (after the last, the first again)
        inc level
        lda level
        cmp #NLEVELS
        bcc :+
        lda #0
        sta level
:       jmp start_level
@over:  lda state_t
        cmp #250
        bne @rts
        jmp goto_menu                   ; back to the menu and the demo
@rts:   rts

; Show banner A (1 the level, 2 stage clear, 3 game over), or none (0): at
; the next state_run (the collision list is read through port 0, and the
; text needs it too).
banner: sta ban_req
        rts

banner_do:
        lda ban_req
        bpl :+
@out:   rts
:       ldx #$FF
        stx ban_req
        ldx mode                        ; the menu has those sprites
        bne @out
        tax
        bne :+
        sta SPRTAB + S_BANNER * 8 + VICX_S_YH
        sta SPRTAB + S_BANNER * 8 + 8 + VICX_S_YH
        rts
:       sta bsel
        dex                             ; 16 characters a banner
        txa
        asl
        asl
        asl
        asl
        clc
        adc #<txt_banner
        sta pp
        lda #>txt_banner
        adc #0
        sta pp + 1
        lda #S_BANNER
        jsr print8
        lda #S_BANNER + 1
        jsr print8
        lda bsel
        cmp #1
        bne :+
        ldx level
        inx
        txa
        ldy #PL_LEVEL
        jsr blit
:       lda #96
        sta SPRTAB + S_BANNER * 8 + VICX_S_YL
        sta SPRTAB + S_BANNER * 8 + 8 + VICX_S_YL
        lda #VICX_S_ON
        sta SPRTAB + S_BANNER * 8 + VICX_S_YH
        sta SPRTAB + S_BANNER * 8 + 8 + VICX_S_YH
        rts

; --- the ships -----------------------------------------------------------------

player:
        lda #0
        sta pl
:       jsr player_one
        inc pl
        lda pl
        cmp nplayers
        bne :-
        rts

; Ship `pl': the stick, a shot, its sprite.
player_one:
        ldx pl
        lda LIVES,x                     ; no ship left: not there
        bne :+
        txa
        clc
        adc #S_PLAYER
        tax
        jmp hide
:       jsr input
        ldx pl
        lda state
        cmp #ST_OVER
        bne :+
        lda #0
        sta joy
:       lda joy
        and #JOY_LEFT
        beq @nl
        sec
        lda pxl,x
        sbc #PSPEED
        sta pxl,x
        lda pxh,x
        sbc #0
        sta pxh,x
        bcs @nl
        lda #0
        sta pxl,x
        sta pxh,x
@nl:    lda joy
        and #JOY_RIGHT
        beq @nr
        clc
        lda pxl,x
        adc #PSPEED
        sta pxl,x
        lda pxh,x
        adc #0
        sta pxh,x
        beq @nr
        lda pxl,x
        cmp #<PXMAX
        bcc @nr
        lda #<PXMAX
        sta pxl,x
@nr:    lda joy
        and #JOY_UP
        beq @nu
        sec
        lda pyy,x
        sbc #PSPEED
        bcc :+
        cmp #PYMIN
        bcs :++
:       lda #PYMIN
:       sta pyy,x
@nu:    lda joy
        and #JOY_DOWN
        beq @nd
        clc
        lda pyy,x
        adc #PSPEED
        bcs :+
        cmp pymax
        bcc :++
:       lda pymax
:       sta pyy,x
@nd:    lda COOL,x                      ; a shot every SHOT_GAP frames while fire is held
        beq :+
        dec COOL,x
        bne @nofire
:       lda joy
        and #JOY_FIRE
        beq @nofire
        lda INV,x
        cmp #INV_HIDE
        bcs @nofire
        lda state
        bne @nofire
        lda #SHOT_GAP
        sta COOL,x
        jsr fire_shot
@nofire:
        ldy pl                          ; Y the player, X its entry
        tya
        clc
        adc #S_PLAYER
        tax
        lda pxl,y
        sta XL,x
        lda pxh,y
        sta XH,x
        lda pyy,y
        sta YL,x
        lda #0
        sta YH,x
        lda #VICX_SW_32 | VICX_SH_32
        sta SZ,x
        lda joy                         ; level, or banking into a turn
        and #JOY_LEFT | JOY_RIGHT
        beq @level
        cmp #JOY_LEFT | JOY_RIGHT
        beq @level
        cmp #JOY_RIGHT
        bne :+
        lda #VICX_SW_32 | VICX_SH_32 | VICX_S_FLIPX
        sta SZ,x
:       lda bank_lo,y
        sta PL,x
        lda bank_hi,y
        sta PH,x
        bne @shown
@level: lda ship_lo,y
        sta PL,x
        lda ship_hi,y
        sta PH,x
@shown: lda INV,y                       ; after a hit: gone, then blinking
        beq @show
        sec
        sbc #1
        sta INV,y
        cmp #INV_HIDE - 1
        bcs @hide
        and #4
        bne @hide
@show:  jmp put_spr
@hide:  jmp hide

; A shot from ship `pl', if one of its entries is free.
fire_shot:
        ldy pl
        ldx shot_base,y
        ldy #NSHOT
:       lda ST,x
        beq :+
        inx
        dey
        bne :-
        rts
:       lda #1
        sta ST,x
        lda #0
        sta AGE,x
        sta YH,x
        ldy pl
        clc
        lda pxl,y
        adc #8
        sta XL,x
        lda pxh,y
        adc #0
        sta XH,x
        sec
        lda pyy,y
        sbc #10
        sta YL,x
        jmp sfx_shot

; The sticks, once a frame, a 1 for each direction held: stk for the first
; player (the joystick in port 2, or the keys W A S D or the cursor keys,
; and space), stk + 1 for the second (port 1, or I J K L and return).  The keyboard's rows are
; port 1's lines, so what reads low with no column chosen is that joystick,
; and those lines are left out of the keys.
sticks:
.ifdef SHOOT_SCRIPT
        lda scr_n                       ; test build: port 2 from a script
        bne @hold
        sta scr_joy                     ; (its end: nothing held from here on)
        ldx scr_i
        lda script,x                    ; frames, then the stick
        beq @have
        sta scr_n
        lda script + 1,x
        sta scr_joy
        inx
        inx
        stx scr_i
@hold:  dec scr_n
@have:  lda scr_joy
.else
        lda $DC00
        eor #$FF
        and #$1F
.endif
        sta stk
        lda #0
        sta mkey
        lda #$FF                        ; port A drives the keyboard's columns
        sta $DC02
        sta $DC00                       ; none chosen
        lda $DC01
        eor #$FF
        sta t0                          ; the lines the joystick holds low
        and #$1F
        sta stk + 1
        lda #$FF                        ; the seven columns the keys are in; most
        sta t1                          ; frames none of them has a key down
        ldx #NCOLS - 1
:       lda col_sel,x
        sta $DC00
        lda $DC01
        ora t0
        sta kcol,x
        and t1
        sta t1
        dex
        bpl :-
        lda #0                          ; port A inputs again, for the joystick
        sta $DC02
        lda t1
        cmp #$FF
        beq @done
        ldx #NKEYS - 1                  ; which keys, then
:       ldy key_col,x
        lda kcol,y
        and key_row,x
        bne :+                          ; not down
        ldy key_who,x
        lda stk,y
        ora key_joy,x
        sta stk,y
:       dex
        bpl :--
        ldy #0                          ; the cursor keys, for the first player:
        lda kcol + 1                    ; with either shift they are up and left
        and #$80
        beq :+
        lda kcol + 6
        and #$10
        bne :++
:       iny
:       lda kcol
        and #$80                        ; cursor down (up)
        bne :+
        lda stk
        ora crs_v,y
        sta stk
:       lda kcol
        and #$04                        ; cursor right (left)
        bne :+
        lda stk
        ora crs_h,y
        sta stk
:       lda kcol + 5                    ; 1 and 2: the menu's first two lines
        lsr
        bcs :+
        lda #1
        sta mkey
:       lda kcol + 5
        and #$08
        bne @done
        lda #2
        sta mkey
@done:  rts

; `joy' for ship `pl': its stick; or, while the demo plays, the first ship
; steers under the lowest enemy above it and holds fire.
input:
        ldx pl
        lda stk,x
        sta joy
.ifndef SHOOT_VIDEO                     ; (for a video the demo's pilot plays the game too)
        lda auto
        bne :+
        rts
:
.endif
        lda frame                       ; every fourth frame: choose the enemy
        and #3
        bne @steer
        lda #<((WIDTH - 32) / 2)        ; none: back to the middle
        sta tgt
        lda #0
        sta tgt + 1
        sta has_tgt
        sta t0                          ; the lowest so far
        ldx #S_ENEMY
@scan:  lda ST,x
        beq @no
        lda YH,x
        bne @no
        lda YL,x
        cmp pyy
        bcs @no
        cmp t0
        bcc @no
        sta t0
        sta has_tgt                     ; (not 0: it is below the top of the window)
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
@steer: lda #0                          ; towards it, and fire only with it
        sta joy                         ; nearly straight ahead
        sec
        lda tgt
        sbc pxl
        sta t0
        lda tgt + 1
        sbc pxh
        bmi @left
        bne @right                      ; 4 or more to the right
        lda t0
        cmp #FIRE_DX
        bcs @right
        jsr @fire
        lda t0
        cmp #4
        bcc @done
@right: lda joy
        ora #JOY_RIGHT
        sta joy
@done:  rts
@left:  cmp #$FF                        ; 4 or more to the left
        bne @goleft
        lda t0
        cmp #<(-FIRE_DX)
        bcc @goleft
        jsr @fire
        lda t0
        cmp #$FD
        bcs @done
@goleft:
        lda joy
        ora #JOY_LEFT
        sta joy
        rts
@fire:  lda has_tgt                     ; (nothing there: no shot)
        beq @done
.ifdef SHOOT_LOAD
  .if SHOOT_LOAD = 3                    ; (=3: the demo never fires, so nothing dies)
        rts
  .endif
.endif
        lda #JOY_FIRE
        sta joy
        rts

; --- the menu -----------------------------------------------------------------

; Either stick (or the keys) moves the menu's cursor; fire starts a game, or
; on the level and volume lines steps it up and round, where left and right
; also change it.  The demo behind goes on to its next level every DEMO_TIME
; * 256 frames.  Nothing while a game is on.
menu_run:
        lda mode
        bne @menu
        rts
@menu:
.ifndef SHOOT_LOAD
        inc dtime
        bne @keys
        inc dtime + 1
        lda dtime + 1
        cmp #DEMO_TIME
        bcc @keys
        lda level
        sta dlevel
        jmp new_game
@keys:
.endif
        lda stk                         ; what was pressed since the last frame
        ora stk + 1
        tax
        lda jprev
        eor #$FF
        stx jprev
        and jprev
        sta jedge
        lda mkey                        ; the keys 1 and 2 start a game at once
        beq :+
        jmp start_game
:       lda jedge
        and #JOY_UP
        beq :+
        lda msel
        beq :+
        dec msel
:       lda jedge
        and #JOY_DOWN
        beq :+
        lda msel
        cmp #3
        bcs :+
        inc msel
:       ldx msel                        ; the cursor: a gnat beside the line
        lda menu_y,x
        sec
        sbc #4
        sta SPRTAB + S_CURSOR * 8 + VICX_S_YL
        lda frame
        and #8
        clc
        adc #<(P_GNAT / 32)
        sta SPRTAB + S_CURSOR * 8 + VICX_S_PAT
        cpx #2
        beq @lvl
        cpx #3
        beq @vol
        lda jedge
        and #JOY_FIRE
        beq @done
        inx                             ; 1 or 2 players
        txa
        jmp start_game
@done:  rts
@lvl:   lda jedge
        and #JOY_LEFT
        beq :+
        lda slevel
        beq @done
        dec slevel
        bpl @lset
:       lda jedge
        and #JOY_RIGHT
        beq :+
        lda slevel
        cmp #NLEVELS - 1
        bcs @done
        inc slevel
        bne @lset
:       lda jedge
        and #JOY_FIRE
        beq @done
        inc slevel
        lda slevel
        cmp #NLEVELS
        bcc @lset
        lda #0
        sta slevel
@lset:  jsr lvl_show                    ; and the demo shows that level
        ldx slevel
        dex
        stx dlevel
        jmp new_game
@vol:   lda jedge
        and #JOY_LEFT
        beq :+
        lda volume
        beq @done
        dec volume
        bpl vol_set
:       lda jedge
        and #JOY_RIGHT
        beq :+
        lda volume
        cmp #9
        bcs @done
        inc volume
        bne vol_set
:       lda jedge
        and #JOY_FIRE
        beq @done
        inc volume
        lda volume
        cmp #10
        bcc vol_set
        lda #0
        sta volume

; The SID's volume from `volume' (0-9), a sound to hear it by, and its digit
; in the menu.
vol_set:
        ldx volume
        lda vol_tab,x
        sta $D418
        jsr sfx_extra
vol_show:
        lda #<(HUD_V + 4 * 512 + 7 * 8)
        sta tdst
        lda #>(HUD_V + 4 * 512 + 7 * 8)
        sta tdst + 1
        lda volume
        ora #$30
        jmp blit_g

; The starting level's digit in the menu.
lvl_show:
        lda #<(LVL_V + 7 * 8)
        sta tdst
        lda #>(LVL_V + 7 * 8)
        sta tdst + 1
        lda slevel
        clc
        adc #$31
        jmp blit_g

; The text sprites become the menu, on its panel (the demo goes on behind).
show_menu:
        lda #M_MENU
        sta mode
        jsr set_layout
        lda #0
        sta msel
        lda #<txt_menu
        sta pp
        lda #>txt_menu
        sta pp + 1
        lda #4                          ; VOLUME, then the other lines: the
        jsr print8                      ; banner's patterns
        lda #5
        jsr print8
        lda #6
        jsr print8
        lda #(LVL_V - HUD_V) / 512      ; and one more
        jsr print8
        jsr lvl_show
        jsr vol_show
        lda #1                          ; the panel takes the explosions' entries
        jsr remap
        ; falls into panel_on

; The menu's panel: six 64x64 sprites behind the text and in front of all
; else: the last text entry and the five after it, which are the first five
; explosions' in a game.
panel_on:
        lda #5
        sta t0
@piece: ldx t0
        lda ent_lo + NTEXT - 1,x
        sta ptr
        lda ent_hi + NTEXT - 1,x
        sta ptr + 1
        ldy #0
        lda panel_x,x
        sta (ptr),y
        iny
        lda panel_xh,x
        sta (ptr),y
        iny
        lda panel_y,x
        sta (ptr),y
        iny
        lda #VICX_S_ON
        sta (ptr),y
        iny
        lda panel_pl,x
        sta (ptr),y
        iny
        lda panel_ph,x
        sta (ptr),y
        iny
        lda #VICX_S_8BIT
        sta (ptr),y
        dec t0
        bpl @piece
        rts

; Where the first five explosions are drawn: A = 0 in their own entries (a
; game), 1 in the second ship's and its first four shots', which the demo
; behind the menu does not use; their own are then the panel's, in front
; of every object.  Those borrowed entries hit nothing while they are
; explosions, so they stay out of the collision list.
remap:  sta t1
        ldx #4
@each:  ldy lend_e,x                    ; Y: the entry lent, X: the explosion
        lda ent_lo,y
        sta ptr
        lda ent_hi,y
        sta ptr + 1
        lda t1
        bne @menu
        lda hit_tab,y                   ; a game: its hit mask back, and the
        ldy #VICX_S_HITS                ; explosion in its own entry
        sta (ptr),y
        lda ent_lo + S_EXPL,x
        sta tab_lo + S_EXPL,x
        lda ent_hi + S_EXPL,x
        sta tab_hi + S_EXPL,x
        bne @next
@menu:  lda #0
        ldy #VICX_S_HITS
        sta (ptr),y
        lda ptr
        sta tab_lo + S_EXPL,x
        lda ptr + 1
        sta tab_hi + S_EXPL,x
@next:  dex
        bpl @each
        rts

; Five lines of 8 characters at (pp) into text sprites 0-4.
print5: lda #0
:       pha
        jsr print8
        pla
        clc
        adc #1
        cmp #5
        bne :-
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
        cpx #S_SHOT + 2 * NSHOT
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
        adc khy,y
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
@guns:  clc                             ; (its y is in the window: YH is 0)
        lda YL,x
        adc bgy
        sta by
        lda #0
        adc #0
        sta by + 1
        sec
        lda bx
        sbc bgx
        sta bx
        bcs :+
        dec bx + 1
:       jsr aim
        jsr spawn_bullet
        lda bgx
        asl
        clc
        adc bx
        sta bx
        bcc :+
        inc bx + 1
:       jsr aim
        jmp spawn_bullet

; A bullet at (bx, by) with velocity (bvx, bvy), colour bcol (0 or 4), in the
; next free entry; none if all NEBUL are flying.  Keeps X.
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

; (bvx, bvy) = a velocity from (bx, by) toward a ship's centre: 2 pixels a
; frame along the longer of dx and dy, and 2 * shorter / longer along the
; other.  Keeps X.
aim:
        ldy #0                          ; at which ship: with two, the enemies
        lda nplayers                    ; take one each, while both have ships
        cmp #2
        bcc @at
        txa
        and #1
        tay
        lda LIVES,y
        bne @at
        tya
        eor #1
        tay
@at:    clc                             ; dx = ship + 12 - bx (centres: 16 - 4)
        lda pxl,y
        adc #12
        sta adx
        lda pxh,y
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
        lda pyy,y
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
:       clc                             ; (move, written out: there are many)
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
        jsr offscreen
        bcc :+
        jsr kill
        jmp @next
:       lda tab_lo,x                    ; and its entry: 8x8, the pattern's high
        sta ptr                         ; byte never changes
        lda tab_hi,x
        sta ptr + 1
        ldy #0
        lda XL,x
        sta (ptr),y
        iny
        lda XH,x
        and #3
        sta (ptr),y
        iny
        lda YL,x
        sta (ptr),y
        iny
        lda YH,x
        and #3
        ora #VICX_S_ON | (G_EBUL << 4)
        sta (ptr),y
        iny
        clc
        lda t1
        adc BC,x
        sta (ptr),y
@next:  inx
        cpx #S_EBUL + NEBUL
        beq :+
        jmp @loop
:       rts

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

; The text sprites for mode A (M_GAME, M_MENU): where each is, its size,
; on or off.
set_layout:
        tax
        lda lay_ofs,x
        tax
        ldy #0                          ; Y: the entry in the table, t0: the sprite
        sty t0
@slot:  lda layout,x
        sta SPRTAB + VICX_S_XL,y
        lda layout + 1,x
        sta SPRTAB + VICX_S_XH,y
        lda layout + 3,x
        sta SPRTAB + VICX_S_ATTR,y
        lda layout + 2,x                ; y: 255 off, 0 the bottom row
        cmp #$FF
        bne :+
        lda #0
        beq @yh
:       cmp #0
        bne :+
        lda ybot
        sta SPRTAB + VICX_S_YL,y
        lda ybot + 1
        ora #VICX_S_ON
        bne @yh
:       sta SPRTAB + VICX_S_YL,y
        lda #VICX_S_ON
@yh:    sta SPRTAB + VICX_S_YH,y
        stx t1
        ldx t0
        lda tpat_lo,x
        sta SPRTAB + VICX_S_PAT,y
        lda tpat_hi,x
        sta SPRTAB + VICX_S_PAT + 1,y
        ldx t1
        inx
        inx
        inx
        inx
        tya
        clc
        adc #8
        tay
        inc t0
        lda t0
        cmp #NTEXT
        bne @slot
        lda mode
        cmp #M_MENU
        bne :+
        lda #<(P_GNAT / 32)             ; the cursor is not text
        sta SPRTAB + S_CURSOR * 8 + VICX_S_PAT
        lda #>(P_GNAT / 32)
        sta SPRTAB + S_CURSOR * 8 + VICX_S_PAT + 1
        ldx #5                          ; the title's two halves, then the
        ldy #5 * 8                      ; lines: their text is in the banner's
@mp:    lda mpat_lo,x                   ; two patterns, one of its own, and
        sta SPRTAB + VICX_S_PAT,y       ; the fifth
        lda mpat_hi,x
        sta SPRTAB + VICX_S_PAT + 1,y
        tya
        sec
        sbc #8
        tay
        dex
        bpl @mp
        rts
:       cmp #M_GAME
        bne :+
        lda nplayers                    ; one player: no second score or ships
        cmp #2
        bcs :+
        lda #0
        sta SPRTAB + 1 * 8 + VICX_S_YH
        sta SPRTAB + 4 * 8 + VICX_S_YH
:       rts

; In a game: the scores (at most two digits a frame), the ships and the frame
; rate, each digit blitted when it has changed.
hud:    lda mode
        beq :+
        rts
:       lda sc_dirty                    ; a score has changed since the last
        beq @ships                      ; time all its digits were right
        lda #0
        sta sc_dirty
        sta hud_p
        lda #2
        sta t0
@pl:    ldx #0                          ; from the highest digit
@digit: stx t1
        ldy hud_p
        lda sc_byte,x                   ; the score byte it is in
        beq @lo
        cmp #1
        beq @mid
        lda SC2,y
        bcs @got
@mid:   lda SC1,y
        bcs @got
@lo:    lda SC0,y
@got:   pha
        txa
        lsr                             ; odd: the byte's low digit
        pla
        bcs :+
        lsr
        lsr
        lsr
        lsr
:       and #$0F
        pha
        lda hud_p                       ; its place: 0-5, or 6-11
        beq :+
        lda #6
:       clc
        adc t1
        tay
        pla
        cmp shown,y
        beq @same
        sta shown,y
        jsr blit
        dec t0
        bne @same
        inc sc_dirty                    ; the rest next frame
        bne @ships
@same:  ldx t1
        inx
        cpx #6
        bne @digit
        inc hud_p
        lda hud_p
        cmp nplayers
        bne @pl
@ships: ldx nplayers
        dex
:       lda LIVES,x
        cmp shown + PL_SHIPS,x
        beq :+
        sta shown + PL_SHIPS,x
        stx t1
        txa
        clc
        adc #PL_SHIPS
        tay
        lda LIVES,x
        jsr blit
        ldx t1
:       dex
        bpl :--
        ldx #1                          ; the frame rate: demo.inc's two digits
@fps:   lda CPU_TEXT + 4,x
        sec
        sbc #$30
        cmp #10
        bcc :+
        lda #10                         ; not a digit: blank
:       cmp shown + PL_FPS,x
        beq :+
        sta shown + PL_FPS,x
        stx t1
        txa
        clc
        adc #PL_FPS
        tay
        lda shown + PL_FPS,x
        jsr blit
        ldx t1
:       dex
        bpl @fps
        rts

; Blit digit A (0-9, 10 = blank) to place Y (PL_*).
blit:   cmp #10
        bcc :+
        lda #$D0                        ; the solid blank, glyph 0 ($D0 + $30)
:       clc
        adc #$30
        tax
        lda dst_lo,y
        sta tdst
        lda dst_hi,y
        sta tdst + 1
        txa
        ; falls into blit_g

; Blit glyph A (a screen code, 0-63) to the pattern bytes at tdst: DMA
; descriptor 2 with a new source and destination.
blit_g: pha
bg_wait:
        lda VICX_DMA_CMD
        bmi bg_wait
        VICX_P0_SET VICX_DMADESC + 2 * 32 + VICX_D_SRC, VICX_STEP_1
        pla
        pha
        and #3                          ; FONT_V + 64 * glyph
        tax
        lda quarter,x
        sta VICX_P0_DATA
        pla
        lsr
        lsr
        clc
        adc #>FONT_V
        sta VICX_P0_DATA
        lda #^FONT_V
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        lda tdst
        sta VICX_P0_DATA
        lda tdst + 1
        sta VICX_P0_DATA
        lda #^HUD_V
        sta VICX_P0_DATA
        lda #0
        sta VICX_P0_DATA
        lda #2
        sta VICX_DMA_CMD
        rts

; Eight characters at (pp) into text sprite A's pattern; pp moves on.
print8: asl
        clc
        adc #>HUD_V
        sta tdst + 1
        lda #<HUD_V
        sta tdst
        lda #0
        sta pi
:       ldy pi
        lda (pp),y
        and #$3F
        jsr blit_g
        clc
        lda tdst
        adc #8
        sta tdst
        inc pi
        lda pi
        cmp #8
        bne :-
        clc
        lda pp
        adc #8
        sta pp
        bcc :+
        inc pp + 1
:       rts

; (For the font.)  Draw `nchr' characters of the text at (pp) through port 0
; (already at the pattern, step 1): an 8-bit pattern nchr * 8 pixels wide and 8 high.  The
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

; (The demo behind the menu is silent: only the menu's own sound, sfx_extra.)
sfx_shot:                               ; voice 1: a falling pulse
        lda mode
        bne sfx_none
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
        lda mode
        bne sfx_none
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
sfx_none:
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
        lda mode
        bne sfx_none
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
; the address of each entry in the table in RAM (tab_lo and tab_hi, which
; objects are written through, start as a copy: see remap)
ent_lo: .repeat NSPR, I
        .byte <(SPRTAB + I * 8)
        .endrepeat
ent_hi: .repeat NSPR, I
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
        ASSET CLD_PAL, VICX_PALETTE + 129 * 4, CLD_PAL_LEN    ; clouds: bank 8
        ASSET SPR32_PAL, VICX_PALETTE + 144 * 4, SPR32_PAL_LEN
        ASSET SPR16_PAL, VICX_PALETTE + 200 * 4, SPR16_PAL_LEN
        ASSET SPR8_PAL, VICX_PALETTE + 216 * 4, SPR8_PAL_LEN
        ASSET PANEL, PANEL_V, PANEL_LEN
        ASSET PANEL_PAL, VICX_PALETTE + 248 * 4, PANEL_PAL_LEN
        ASSET LOGO, LOGO_V, LOGO_LEN
        ASSET LOGO_PAL, VICX_PALETTE + (LOGO_BANK * 16 + 1) * 4, LOGO_PAL_LEN
assets_end:
; and with each level: its ground's tiles, map and colours (entries 16-127)
; and its end enemy's pattern and colours (224-247) to VRAM, its wave script
; to RAM; LV_SIZE bytes a level
LV_SIZE = 48
lv_assets:
.repeat NLEVELS, I
        .faraddr .ident(.sprintf("GND%d_TILES", I + 1)), GND_TILES_V
        .word .ident(.sprintf("GND%d_TILES_LEN", I + 1))
        .faraddr .ident(.sprintf("GND%d_MAP", I + 1)), GND_MAP_V
        .word .ident(.sprintf("GND%d_MAP_LEN", I + 1))
        .faraddr .ident(.sprintf("GND%d_PAL", I + 1)), VICX_PALETTE + 16 * 4
        .word .ident(.sprintf("GND%d_PAL_LEN", I + 1))
        .faraddr .ident(.sprintf("BOSS%d", I + 1)), BOSS_V
        .word .ident(.sprintf("BOSS%d_LEN", I + 1))
        .faraddr .ident(.sprintf("BOSS%d_PAL", I + 1)), VICX_PALETTE + 224 * 4
        .word .ident(.sprintf("BOSS%d_PAL_LEN", I + 1))
        .faraddr .ident(.sprintf("WAVES%d", I + 1)), WAVES_RAM
        .word .ident(.sprintf("WAVES%d_LEN", I + 1))
.endrepeat

; +7 of each entry: the groups it hits
hit_tab:
        .res S_EBUL, 0                          ; text, explosions
        .res NEBUL, G_PLAYER                    ; enemy bullets
        .res 2, G_EBUL | G_ENEMY                ; the ships
        .res 2 * NSHOT, G_ENEMY                 ; their shots
        .res NSPR - S_ENEMY, G_PLAYER | G_SHOT  ; enemies

; enemy kinds, in tables.inc's order: K_GNAT, K_WING, K_POD, K_BOSS
k_size: .byte VICX_SW_16 | VICX_SH_16, VICX_SW_32 | VICX_SH_32, VICX_SW_32 | VICX_SH_32, VICX_SW_64 | VICX_SH_64
k_plo:  .byte <(P_GNAT / 32), <(P_WING / 32), <(P_POD / 32), <(BOSS_V / 32)
k_phi:  .byte >(P_GNAT / 32), >(P_WING / 32), >(P_POD / 32), >(BOSS_V / 32)
k_h:    .byte 16, 32, 32, 64                    ; height
k_hx:   .byte 8, 16, 16, 64                     ; centre (the boss: of both halves)
k_hy:   .byte 8, 16, 16, 0                      ; (the boss: lv_bosscy)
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

; the two ships: patterns, and each one's first shot entry
ship_lo: .byte <(P_SHIP / 32), <(P_SHIP2 / 32)
ship_hi: .byte >(P_SHIP / 32), >(P_SHIP2 / 32)
bank_lo: .byte <(P_BANK / 32), <(P_BANK2 / 32)
bank_hi: .byte >(P_BANK / 32), >(P_BANK2 / 32)
shot_base: .byte S_SHOT, S_SHOT + NSHOT

; the text sprites' patterns
tpat_lo: .repeat NTPAT, I
        .byte <((HUD_V + I * 512) / 32)
        .endrepeat
        .byte <((HUD_V + (NTPAT - 1) * 512) / 32)       ; (the eighth entry: off in a game)
tpat_hi: .repeat NTPAT, I
        .byte >((HUD_V + I * 512) / 32)
        .endrepeat
        .byte >((HUD_V + (NTPAT - 1) * 512) / 32)
; and in the menu, entries 0-5: the title's halves, 1 PLAYER, 2 PLAYER, LEVEL, VOLUME
MP0 = LOGO_V / 32
MP1 = (LOGO_V + 2048) / 32
MP2 = (HUD_V + 5 * 512) / 32
MP3 = (HUD_V + 6 * 512) / 32
MP4 = LVL_V / 32
MP5 = (HUD_V + 4 * 512) / 32
mpat_lo: .byte <MP0, <MP1, <MP2, <MP3, <MP4, <MP5
mpat_hi: .byte >MP0, >MP1, >MP2, >MP3, >MP4, >MP5
quarter: .byte 0, 64, 128, 192
.assert <HUD_V = 0 .and <FONT_V = 0, error, "HUD_V and FONT_V must start on a page"

; where each text sprite is in each mode: x, size, y (0: the bottom row,
; 255: off), attributes
.macro ROW xpos, size, ypos, attr
        .byte <(xpos), (>(xpos)) | (size), ypos, attr
.endmacro
T64 = VICX_SW_64 | VICX_SH_8
A8  = VICX_S_8BIT
AD  = VICX_S_8BIT | VICX_S_DOUBLE
MENU_X = (WIDTH - 128) / 2
lay_ofs: .byte 0, NTEXT * 4
layout: ROW 8, T64, 4, A8               ; a game: the first player's score
        ROW WIDTH - 72, T64, 4, A8      ; the second's
        ROW 160, T64, 4, A8             ; the frame rate
        ROW 8, T64, 0, A8               ; ships
        ROW WIDTH - 72, T64, 0, A8
        ROW 128, T64, 255, A8           ; the banner, when there is one
        ROW 192, T64, 255, A8
        ROW 0, T64, 255, A8             ; (not used in a game)
        ROW MENU_X, VICX_SW_64 | VICX_SH_64, LOGO_Y, LOGO_BANK  ; the menu: the title's two halves
        ROW MENU_X + 64, VICX_SW_64 | VICX_SH_64, LOGO_Y, LOGO_BANK
        ROW MENU_X, T64, 106, AD        ; the four lines, double width
        ROW MENU_X, T64, 118, AD
        ROW MENU_X, T64, 130, AD
        ROW MENU_X, T64, 142, AD
        ROW MENU_X - 24, VICX_SW_16 | VICX_SH_16, 102, A8    ; the cursor
        ROW 0, T64, 255, A8             ; (a piece of the panel: panel_on)
menu_y: .byte 106, 118, 130, 142
vol_tab: .byte 0, 2, 3, 5, 7, 8, 10, 12, 13, 15       ; the SID's volume for 0-9

; the panel's six pieces (entries NTEXT - 1 and up): where, and which pattern
; which way round; and the entries its explosions borrow meanwhile
P64 = VICX_SW_64 | VICX_SH_64
.macro PIECE xpos, flips
        .byte (>(xpos)) | P64 | (flips)
.endmacro
lend_e:   .byte S_PLAYER + 1, S_SHOT + NSHOT, S_SHOT + NSHOT + 1, S_SHOT + NSHOT + 2, S_SHOT + NSHOT + 3
.assert NEXPL >= 5, error, "the panel needs five explosion entries"
panel_x:  .byte <PANEL_X, <(PANEL_X + 64), <(PANEL_X + 128), <PANEL_X, <(PANEL_X + 64), <(PANEL_X + 128)
panel_xh: PIECE PANEL_X, 0
          PIECE PANEL_X + 64, 0
          PIECE PANEL_X + 128, VICX_S_FLIPX
          PIECE PANEL_X, VICX_S_FLIPY
          PIECE PANEL_X + 64, VICX_S_FLIPY
          PIECE PANEL_X + 128, VICX_S_FLIPX | VICX_S_FLIPY
panel_y:  .byte PANEL_Y, PANEL_Y, PANEL_Y, PANEL_Y + 64, PANEL_Y + 64, PANEL_Y + 64
panel_pl: .byte <(PANEL_V / 32), <((PANEL_V + 4096) / 32), <(PANEL_V / 32), <(PANEL_V / 32), <((PANEL_V + 4096) / 32), <(PANEL_V / 32)
panel_ph: .byte >(PANEL_V / 32), >((PANEL_V + 4096) / 32), >(PANEL_V / 32), >(PANEL_V / 32), >((PANEL_V + 4096) / 32), >(PANEL_V / 32)
.assert NSHOT >= 4, error, "the panel needs four of the second ship's shot entries"

; the keys: the keyboard matrix columns to read (port A, a 0 chooses one),
; then for each key its column (an index into col_sel), its row (port B),
; whose stick and which direction
NCOLS = 7
col_sel: .byte $FE, $FD, $FB, $EF, $DF, $7F, $BF        ; columns 0, 1, 2, 4, 5, 7, 6
crs_v:   .byte JOY_DOWN, JOY_UP                 ; a cursor key plain, and shifted
crs_h:   .byte JOY_RIGHT, JOY_LEFT
NKEYS = 10
key_col: .byte 1, 1, 1, 2, 5, 3, 3, 3, 4, 0
key_row: .byte $02, $20, $04, $04, $10, $02, $20, $04, $04, $02
key_who: .byte 0, 0, 0, 0, 0, 1, 1, 1, 1, 1
key_joy: .byte JOY_UP, JOY_DOWN, JOY_LEFT, JOY_RIGHT, JOY_FIRE   ; W S A D space
         .byte JOY_UP, JOY_DOWN, JOY_LEFT, JOY_RIGHT, JOY_FIRE   ; I K J L return

; the digits on screen (blit's places): in the text sprites' patterns
SC_A = HUD_V + 2 * 8                    ; "1:000000"
SC_B = HUD_V + 512 + 2 * 8              ; "2:000000"
FPS  = HUD_V + 2 * 512 + 4 * 8          ; "FPS 50"
SH_A = HUD_V + 3 * 512 + 6 * 8          ; "SHIPS 5"
SH_B = HUD_V + 4 * 512 + 6 * 8
LVL  = HUD_V + 6 * 512 + 8              ; "LEVEL" " 1"
dst_lo: .repeat 6, I
        .byte <(SC_A + I * 8)
        .endrepeat
        .repeat 6, I
        .byte <(SC_B + I * 8)
        .endrepeat
        .byte <SH_A, <SH_B, <FPS, <(FPS + 8), <LVL
dst_hi: .repeat 6, I
        .byte >(SC_A + I * 8)
        .endrepeat
        .repeat 6, I
        .byte >(SC_B + I * 8)
        .endrepeat
        .byte >SH_A, >SH_B, >FPS, >(FPS + 8), >LVL
sc_byte: .byte 2, 2, 1, 1, 0, 0         ; the score byte each digit is in

txt_game:                               ; text sprites 0-4 in a game
        .byte "1:000000"
        .byte "2:000000"
        .byte "FPS     "
        .byte "SHIPS 5 "
        .byte "SHIPS 5 "
txt_banner:                             ; 16 characters each
        .byte "   LEVEL 1      "
        .byte "   STAGE CLEAR  "
        .byte "    GAME OVER   "
txt_menu:                               ; the menu's text (show_menu)
        .byte "VOLUME 9"                ; pattern 4
        .byte "1 PLAYER"                ; patterns 5 and 6
        .byte "2 PLAYER"
        .byte "LEVEL  1"                ; LVL_V

msg_nospr:
.ifdef SPR64
        .byte "THIS BUILD OF VIC-X HAS FEWER THAN 64", 13
        .byte "SPRITE ENTRIES; SKY RAXOR NEEDS 64.", 0
.else
        .byte "THIS BUILD OF VIC-X HAS FEWER THAN 80", 13
        .byte "SPRITE ENTRIES. USE SKY RAXOR BUILT", 13
        .byte "FOR 64: VICX_DEMO_DEFS=SPR64.", 0
.endif

.ifdef SHOOT_SCRIPT
; frames, stick (port 2); a frames byte of 0 ends it (then nothing is held)
script: .byte 100, 0
  .if SHOOT_SCRIPT = 3                  ; the volume, down three
        .byte 2, JOY_DOWN, 10, 0, 2, JOY_DOWN, 10, 0, 2, JOY_DOWN, 10, 0
        .byte 2, JOY_LEFT, 10, 0, 2, JOY_LEFT, 10, 0, 2, JOY_LEFT
  .else
    .if SHOOT_SCRIPT = 5                ; for a video: the menu, a look at every level, then level 2
        .byte 150, 0, 2, JOY_DOWN, 20, 0, 2, JOY_DOWN, 40, 0
        .byte 2, JOY_RIGHT, 160, 0, 2, JOY_RIGHT, 160, 0, 2, JOY_RIGHT, 160, 0
        .byte 2, JOY_LEFT, 20, 0, 2, JOY_LEFT, 100, 0
        .byte 2, JOY_UP, 20, 0, 2, JOY_UP, 40, 0
    .endif
    .if SHOOT_SCRIPT = 4                ; level 3, one player
        .byte 2, JOY_DOWN, 10, 0, 2, JOY_DOWN, 10, 0
        .byte 2, JOY_RIGHT, 40, 0, 2, JOY_RIGHT, 40, 0
        .byte 2, JOY_UP, 10, 0, 2, JOY_UP, 10, 0
    .endif
    .if SHOOT_SCRIPT = 2                ; two players
        .byte 2, JOY_DOWN, 10, 0
    .endif
        .byte 2, JOY_FIRE, 20, 0        ; start
.ifndef SHOOT_VIDEO
        .byte 50, JOY_LEFT | JOY_FIRE
        .byte 110, JOY_RIGHT | JOY_FIRE
        .byte 30, JOY_UP | JOY_FIRE
        .byte 60, JOY_LEFT | JOY_UP
        .byte 200, JOY_FIRE
        .byte 40, JOY_DOWN | JOY_RIGHT | JOY_FIRE
.endif
  .endif
        .byte 0
.endif

.bss
SPRTAB: .res NSPR * 8           ; the sprite table being built
tab_lo: .res NSPR               ; where each object's entry is in it (remap)
tab_hi: .res NSPR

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
ctrl_x8:    .res 1              ; CTRL bit 5 if the build has it
has_math:   .res 1
nchr:       .res 1
space:      .res 1
rbg:        .res 1
auto:       .res 1              ; the demo plays itself
level:      .res 1              ; 0 = the first
ctrl_on:    .res 1              ; CTRL while the game shows
kf:         .res 4              ; this level: frames between shots, by kind
khy:        .res 4              ; the centre's y, by kind
bgx:        .res 1              ; its end enemy's guns: how far each side of the centre
bgy:        .res 1              ; and how far down
khp:        .res 4              ; and hit points
snd_w3:     .res 1              ; voice 3's waveform
state:      .res 1
state_t:    .res 1
ban_t:      .res 1
SC0:        .res 2              ; per player: the score in BCD, low byte first
SC1:        .res 2
SC2:        .res 2
LIVES:      .res 2              ; ships
NEXT:       .res 2              ; SC2 at the next extra ship
INV:        .res 2              ; frames left after a hit
COOL:       .res 2              ; frames to the next shot
shown:      .res NPLACES        ; the digits on screen
nplayers:   .res 1
mode:       .res 1              ; M_GAME, M_MENU
volume:     .res 1              ; 0-9
msel:       .res 1              ; the menu's cursor, 0-3
slevel:     .res 1              ; the level a game starts at (the menu)
dlevel:     .res 1              ; the demo's last level
dtime:      .res 2              ; frames the demo has shown its level
stk:        .res 2              ; the sticks this frame: port 2, port 1
kcol:       .res 7              ; the keyboard's columns this frame (col_sel)
mkey:       .res 1              ; 1 or 2 while that key is down (the menu)
jprev:      .res 1              ; menu: the sticks last frame, and what is new
jedge:      .res 1
gch:        .res 1              ; the font: the character being drawn
ban_req:    .res 1              ; the banner asked for ($FF: none)
bsel:       .res 1
hitp:       .res 1              ; the player a hit belongs to
dead_e:     .res 1
hud_p:      .res 1
sc_dirty:   .res 1              ; a score digit on screen may be out of date
tgt:        .res 2              ; where the demo steers
has_tgt:    .res 1              ; to an enemy (not 0), or back to the middle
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
