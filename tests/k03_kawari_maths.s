; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; k03_kawari_maths - Kawari's maths registers on the X6 unit
; (notes/v3-plan.md section 8.2): operands high byte first at $D02F-$D032,
; the operator codes (0 UMULT, 1 UDIV, 2 SMULT, 3 SDIV), the 32-bit product
; highest byte first, a divide's remainder in $D02F-$D030 and quotient in
; $D031-$D032, the divide-by-zero flag, and a reserved operator doing
; nothing.  Results are read straight after the operator, as Kawari's own
; mathtest does.
;
; RUN: -vicx -vicxfeat2 255 -vicxkawari

.include "harness.inc"

.macro OPS op1, op2
        lda #>(op1)
        sta KW_OP1_HI
        lda #<(op1)
        sta KW_OP1_LO
        lda #>(op2)
        sta KW_OP2_HI
        lda #<(op2)
        sta KW_OP2_LO
.endmacro

.macro RESULT r, code
        EXPECT KW_OP1_HI, <((r) >> 24), code
        EXPECT KW_OP1_LO, <((r) >> 16), code
        EXPECT KW_OP2_HI, <((r) >> 8), code
        EXPECT KW_OP2_LO, <(r), code
.endmacro

.code
main:
        KW_UNLOCK_SEQ

        OPS $FFFF, $FFFF                ; UMULT
        lda #0
        sta KW_OPER
        RESULT $FFFE0001, 2
        EXPECT KW_OPER, 0, 3

        OPS $8001, $7FFF                ; SMULT -32767 * 32767 = -1073676289
        lda #2
        sta KW_OPER
        RESULT $C000FFFF, 4

        OPS 1000, 7                     ; UDIV: remainder 6, quotient 142
        lda #1
        sta KW_OPER
        RESULT $0006008E, 5

        OPS $FC18, 7                    ; SDIV -1000 / 7: remainder -6, quotient -142
        lda #3
        sta KW_OPER
        RESULT $FFFAFF72, 6

        OPS 1234, 0                     ; divide by zero
        lda #1
        sta KW_OPER
        EXPECT KW_OPER, 1, 7

        OPS 3, 4                        ; reserved code: nothing changes
        lda #4
        sta KW_OPER
        EXPECT KW_OPER, 1, 8
        lda #0                          ; the next operation clears the flag
        sta KW_OPER
        RESULT 12, 9
        EXPECT KW_OPER, 0, 10
        PASS
