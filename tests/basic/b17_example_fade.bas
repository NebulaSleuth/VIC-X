# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# The design's third example: PALSAVE, then PALFADE down to black, one step
# every two frames, on an 8-bit bitmap of colour 1.  Then it checks that
# PALFADE 0,255,16 brings the saved colours back.
# RUN: -vicx
# PIXEL: 100 100 000000
10 print chr$(147);:vxon:vmode 1:vcls 1:pal 1,200,100,50
100 palsave:for l=16 to 0 step -1:palfade 0,255,l:vsync 2:next
110 r=1:if vpeek($20004) or vpeek($20005) or vpeek($20006) then 900
120 palfade 0,255,16:r=2:if vpeek($20004)<>200 or vpeek($20006)<>50 then 900
130 palfade 0,255,0:r=0
900 poke 55295,r
