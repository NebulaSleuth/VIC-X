# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# VX80's line input: INPUT after its prompt gets only what was typed, DEL
# and INST edit the line, and a quoted string keeps its case.  Then SYS
# 36867 goes to 40 columns: layer 0 and CTRL are as before 80 columns
# (VXON left them clear) and PRINT goes to the VIC-II's screen; SYS 36864
# comes back to 80, with the screen cleared.
#
# PRG: vx80
# RUN: -vicx -vicxbasic {basic}/vxbasic.bin
# THEN: bob
# THEN: abx\x14c
# THEN: a\x9d\x94z
10 vxon:m=$1e000
20 input "name";a$
30 r=1:if a$<>"bob" then 900
40 input b$
50 r=2:if b$<>"abc" then 900
60 input c$
70 r=3:if c$<>"za" then 900
80 sys 36867
90 r=4:if vpeek($20800)<>0 or peek(53320)<>0 then 900
100 print chr$(147);"x"
110 r=5:if peek(1024)<>24 then 900
120 sys 36864
130 r=6:if peek(53320)<>49 or vpeek(m)<>32 then 900
140 print "y":r=7:if vpeek(m)<>25 then 900
150 r=0
900 poke 55295,r
