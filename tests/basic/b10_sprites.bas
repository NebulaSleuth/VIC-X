# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# SPRITE (define, then move: size and flags kept), the CTRL sprite bit set
# by the first SPRITE, SPROFF (one and a range), SPRGROUP, and HIT on two
# overlapping 8x8 8-bit sprites (pattern by BFILL).  Entry n is at
# $20400 + 8n.
10 vxon:sprite 3,300,260,$10000,16,32,16+256+1024:a=$20418:r=1
15 if vpeek(a)<>44 or vpeek(a+1)<>$65 or vpeek(a+2)<>4 then 900
20 r=2:if vpeek(a+3)<>$0d or vpeek(a+4) or vpeek(a+5)<>8 then 900
25 if vpeek(a+6)<>16 or (peek(53320)and 4)=0 then 900
30 sprite 3,10,20:r=3:if vpeek(a)<>10 or vpeek(a+1)<>$64 then 900
35 if vpeek(a+2)<>20 or vpeek(a+3)<>$0c then 900
40 sproff 3:r=4:if vpeek(a+3)<>8 then 900
50 sprite 4,0,0,0,8,8:sprite 5,0,0,0,8,8:sproff 4,5:r=5
55 if vpeek(a+11) or vpeek(a+19) then 900
60 sprgroup 3,5,2:r=6:if vpeek(a+3)<>$58 or vpeek(a+7)<>2 then 900
70 bfill 1,$10000,64,41:sprite 0,10,10,$10000,8,8,16:sprgroup 0,1,0
75 sprite 1,14,12,$10000,8,8,16:sprgroup 1,1,0:vsync 3:r=7
80 if hit(0)<>1 or hit(1)<>0 or hit(-1)<>1 or hit(2)<>-1 then 900
90 sproff 0,127:vsync 3:r=8:if hit(-1) or hit(0)<>-1 then 900
100 r=0
900 poke 55295,r
