; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; t09_snapshot - VIC-X state survives a snapshot save and load.
;
; Run 1 sets up VIC-X state (unlocked, CTRL with the palette remap, port
; addresses, palette entry 0 = red, a VRAM byte; v3: port offsets; v2: the
; maths unit after a divide by zero), calls a trap at $033C
; where a monitor tracepoint saves a snapshot, then checks the state and
; exits through the debug cartridge.
;
; Runs 2 and 3 start from that snapshot instead of the PRG, so their checks
; only pass if the snapshot restored VIC-X; run 3 starts with VIC-X disabled
; and the snapshot must enable it.  Loading a snapshot detaches all
; cartridges, the debug cartridge included, so these runs report on screen:
; the result hook sets palette entry 6 to green (pass) or magenta (fail)
; and shows it as the background, and the run ends at the cycle limit with
; a screenshot.  The border (colour 0) must show the remapped red.
;
; Run 1 has every feature switched on (-vicxfeat2 255) and runs 2 and 3
; start with the default set, so the snapshot must bring the feature set
; with it: the port offsets are checked after the load.  Run 4 starts
; without the v2.1 frame latch: the snapshot turns it on, and CTRL bit 6
; (set in run 1) must still be there.
;
; RUN: -vicx -vicxfeat2 255 -moncommands {tests}/t09_snapshot.mon
; RUN: -vicx -autostart {build}/t09_snapshot.vsf
; EXIT: cycle-limit
; PIXEL: 4 4 FF0000
; PIXEL: 192 150 00FF00
; RUN: +vicx -autostart {build}/t09_snapshot.vsf
; EXIT: cycle-limit
; PIXEL: 4 4 FF0000
; PIXEL: 192 150 00FF00
; RUN: -vicx +vicxframelatch -autostart {build}/t09_snapshot.vsf
; EXIT: cycle-limit
; PIXEL: 4 4 FF0000
; PIXEL: 192 150 00FF00

TRAP  = $033C
RESULT_HOOK = show_result

.include "harness.inc"

.code
main:
        lda #$20                        ; clear the screen
        ldx #0
:       sta $0400,x
        sta $0500,x
        sta $0600,x
        sta $06E8,x
        inx
        bne :-
        lda #$00
        sta $D020
        sta $D021
        lda #$60                        ; RTS
        sta TRAP

        VICX_UNLOCK_SEQ
        VICX_P0_SET VICX_PALETTE, VICX_STEP_1
        lda #$FF
        sta VICX_P0_DATA
        lda #$00
        sta VICX_P0_DATA
        sta VICX_P0_DATA
        VICX_P0_SET $1ABCD, VICX_STEP_0
        lda #$A5
        sta VICX_P0_DATA
        ; v3: a byte at $1ABCD + 5 through ODATA; offsets 5 and 3
        lda #$05
        sta VICX_P0_OFS
        lda #$C3
        sta VICX_P0_ODATA
        lda #$03
        sta VICX_P1_OFS
        ; v2: the maths unit after $1234 / 0 (R = $1234FFFF, flag set)
        lda #$34
        sta VICX_MATH_AL
        lda #$12
        sta VICX_MATH_AH
        lda #$00
        sta VICX_MATH_BL
        sta VICX_MATH_BH
        lda #VICX_MATH_DIVU
        sta VICX_MATH_OP
:       bit VICX_MATH_OP
        bmi :-
        ; then a new B, which the snapshot must keep (it leaves R and the flag)
        lda #$78
        sta VICX_MATH_BL
        lda #$56
        sta VICX_MATH_BH
        VICX_P0_SET $12345, VICX_STEP_160 | VICX_STEP_BACK
        lda #$67
        sta VICX_P1_ADDRL
        lda #VICX_CTRL_PALMAP | VICX_CTRL_BGTRANS | VICX_CTRL_FLATCH
        sta VICX_CTRL

        jsr TRAP                        ; run 1: snapshot saved here
        WAIT_FRAMES 2

        ; --- checks (runs 2 and 3 resume here) ----------------------------
        EXPECT VICX_ID0, $56, 2         ; still unlocked
        EXPECT VICX_CTRL, VICX_CTRL_PALMAP | VICX_CTRL_BGTRANS | VICX_CTRL_FLATCH, 3
        EXPECT VICX_P1_ADDRL, $67, 4
        EXPECT VICX_P0_ADDRL, <$12345, 5
        EXPECT VICX_P0_ADDRM, >$12345, 6
        EXPECT VICX_P0_ADDRH, VICX_STEP_160 | VICX_STEP_BACK | $01, 7
        VICX_P0_SET $1ABCD, VICX_STEP_0
        EXPECT VICX_P0_ODATA, $C3, 12  ; v3: the offset still applies
        EXPECT VICX_P0_DATA, $A5, 8
        VICX_P0_SET VICX_PALETTE, VICX_STEP_1
        EXPECT VICX_P0_DATA, $FF, 9
        EXPECT VICX_P0_DATA, $00, 10
        EXPECT VICX_P0_DATA, $00, 11
        ; v2 and v3 state
        EXPECT VICX_P0_OFS,  $05, 13
        EXPECT VICX_P1_OFS,  $03, 14
        EXPECT VICX_MATH_AL, $34, 15
        EXPECT VICX_MATH_AH, $12, 16
        EXPECT VICX_MATH_BL, $78, 17
        EXPECT VICX_MATH_BH, $56, 23
        EXPECT VICX_MATH_OP, VICX_MATH_DIV0, 18
        EXPECT VICX_MATH_R0, $FF, 19
        EXPECT VICX_MATH_R1, $FF, 20
        EXPECT VICX_MATH_R2, $34, 21
        EXPECT VICX_MATH_R3, $12, 22
        PASS

; Show the result: background = colour 6, palette entry 6 = green on pass,
; magenta on fail.  Keeps A (the result code).
show_result:
        sta result
        VICX_P0_SET VICX_PALETTE + 6*4, VICX_STEP_1
        lda result
        bne @fail
        lda #$00
        sta VICX_P0_DATA
        lda #$FF
        sta VICX_P0_DATA
        lda #$00
        sta VICX_P0_DATA
        beq @show
@fail:  lda #$FF
        sta VICX_P0_DATA
        lda #$00
        sta VICX_P0_DATA
        lda #$FF
        sta VICX_P0_DATA
@show:  lda #$06
        sta $D021
        WAIT_FRAMES 2                   ; the remap is applied per frame
        lda result
        rts

.bss
result: .res 1
