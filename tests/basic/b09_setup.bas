# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# Setup commands, read back with VPEEK and PEEK: PAL, PALSAVE ($1FC00),
# PALFADE, VCTRL, PRIO, WIDE, LAYER, SCROLL, TILE, VMODE 4 (tile map at 0,
# tiles at $2000, 64 x 32, cleared), a LAYER bitmap as the drawing layer, and
# VMODE 0.
10 vxon:pal 5,10,20,30:pal 6,40,50,60:r=1:if vpeek($20014)<>10 then 900
15 if vpeek($20015)<>20 or vpeek($20016)<>30 then 900
20 palsave:r=2:if vpeek($1fc14)<>10 or vpeek($1fc1a)<>60 then 900
30 palfade 5,5,8:r=3:if vpeek($20014)<>5 or vpeek($20016)<>15 then 900
35 if vpeek($20018)<>40 then 900
40 palfade 5,6,0:r=4:if vpeek($20015) or vpeek($2001a) then 900
45 palfade 0,255,16:if vpeek($20016)<>30 or vpeek($20019)<>50 then 900
50 vctrl 5:r=5:if peek(53320)<>5 then 900
60 prio 3,2,1,0:r=6:if vpeek($20840)<>27 then 900
70 wide 1,2,3,255:r=7:if vpeek($20842)<>1 or vpeek($20845)<>255 then 900
80 layer 1,1,$4000,$8000,64,128:r=8:if vpeek($20821)<>9 then 900
85 if vpeek($20823)<>$40 or vpeek($20826)<>$80 or vpeek($20820)<>1 then 900
90 scroll 1,300,513:r=9:if vpeek($20828)<>44 or vpeek($20829)<>1 then 900
95 if vpeek($2082a)<>1 or vpeek($2082b)<>2 then 900
100 tile 1,2,3,7,3:r=10:if vpeek($4184)<>7 or vpeek($4185)<>12 then 900
105 tile 1,0,0,511,16:if vpeek($4000)<>255 or vpeek($4001)<>17 then 900
110 vpoke 0,9:vmode 4:r=11:if vpeek($20800)<>1 or vpeek($20801)<>1 then 900
115 if vpeek(0) or vpeek(4095) or (peek(53320)and 1)=0 then 900
120 layer 0,3,$100:r=12:plot 1,0,9:if vpeek($101)<>9 or vpeek($20802) then 900
125 if vpeek($20803)<>1 then 900
130 vmode 0:r=13:if peek(53320)and 1 then 900
140 r=0
900 poke 55295,r
