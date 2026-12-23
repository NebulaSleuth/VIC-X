# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# VX80 (vx80/): installed by its PRG, it shows 80 columns, and this program
# is typed through its line editor.  Then PRINT: screen codes in VRAM at
# $1E000 (80 a row), the colour in the attributes 2000 further on, the
# cursor in 211/214, a line that runs past column 79 goes on in the next
# row, and a screen full of lines scrolls.  The layer is a hires text
# layer; BASIC ends at $9000.  VIC-X BASIC is there by the host for VPEEK.
#
# PRG: vx80
# RUN: -vicx -vicxbasic {basic}/vxbasic.bin
# HPIXEL: 64 35 FFFFFF
10 vxon
20 c=peek(646):print chr$(147);"hello":m=$1e000:a=m+2000
30 r=1:if vpeek(m)<>8 or vpeek(m+4)<>15 then 900
40 r=2:if peek(211)<>0 or peek(214)<>1 then 900
50 print tab(70);"abcdefghijkl"
60 r=3:if vpeek(m+80+70)<>1 or vpeek(m+80+79)<>10 then 900
70 r=4:if vpeek(m+160)<>11 or vpeek(m+161)<>12 then 900
80 poke 646,2:print"x";:poke 646,c
90 r=5:if vpeek(m+240)<>24 or vpeek(a+240)<>2 or vpeek(a)<>c then 900
100 print:print chr$(18);"r";chr$(146);"s"
110 r=6:if vpeek(m+320)<>18+128 or vpeek(m+321)<>19 then 900
120 for i=1 to 30:print i:next
130 r=7:if vpeek(m+23*80+1)<>51 or vpeek(m+23*80+2)<>48 then 900
140 r=8:if vpeek(m+24*80)<>32 or peek(214)<>24 then 900
150 r=9:if vpeek($20800)<>208 or vpeek($20802)<>0 or vpeek($20804)<>1 then 900
160 r=10:if peek(56)<>144 then 900
170 print chr$(147);chr$(5);chr$(18);" "
175 for i=1 to 200:next
180 r=0
900 poke 55295,r
