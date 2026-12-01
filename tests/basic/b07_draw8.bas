# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# VMODE 1 (320x200, 8 bits, VRAM 0, stride 320): VCLS, PLOT, LINE in every
# direction, BOX outline and filled, and clipping, checked with VPEEK; then
# the screen through the palette (window at 32,35 in the screenshot).
# RUN: -vicx
# PIXEL: 132 185 FF0000
# PIXEL: 131 185 0000FF
# PIXEL: 351 234 0000FF
# PIXEL: 172 175 00FF00
10 print chr$(147);:vxon:vmode 1:r=1:if vpeek(0) or vpeek(63999) then 900
20 pal 3,0,0,255:pal 9,255,0,0:pal 10,0,255,0
30 vcls 3:r=2:if vpeek(0)<>3 or vpeek(63999)<>3 or vpeek(32000)<>3 then 900
40 plot 10,20,5:r=3:if vpeek(6410)<>5 or vpeek(6411)<>3 then 900
50 line 0,50,9,50,7:s=0:for i=0 to 10:s=s+vpeek(16000+i):next
55 r=4:if s<>73 then 900
60 line 9,60,0,60,8:s=0:for i=0 to 9:s=s+vpeek(19200+i):next:r=5
65 if s<>80 then 900
70 line 5,100,5,110,4:r=6:if vpeek(32005)<>4 or vpeek(35205)<>4 then 900
75 if vpeek(35525)<>3 or vpeek(31685)<>3 then 900
80 line 103,103,100,100,6:r=7:s=0:for i=0 to 3:s=s+vpeek(32100+321*i):next
85 if s<>24 or vpeek(32101)<>3 then 900
90 box 20,120,29,129,6:r=8:a=38400:if vpeek(a+20)<>6 or vpeek(a+29)<>6 then 900
95 if vpeek(a+2900)<>6 or vpeek(a+1625)<>3 or vpeek(a+1620)<>6 then 900
100 box 49,129,40,120,2,1:r=9:if vpeek(a+1645)<>2 or vpeek(a+1650)<>3 then 900
105 if vpeek(a+1639)<>3 or vpeek(a+3245)<>3 or vpeek(a+2929)<>2 then 900
110 plot 400,10,1:plot 10,250,1:r=10:if vpeek(3600)<>3 then 900
120 line 300,190,340,190,11:r=11:if vpeek(61119)<>11 then 900
125 if vpeek(61120)<>3 then 900
130 box 100,150,199,199,9,1:line 140,140,140,145,10:r=0
900 poke 55295,r
