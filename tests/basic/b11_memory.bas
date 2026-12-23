# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# VPOKE (VRAM and a register), XPOKE/XPEEK, BLIT (VRAM, XRAM and C64 RAM,
# linear, 2D and masked), BFILL (linear and 2D), VSYNC, VBUSY and VX.  XRAM
# is VICE's REU.
# RUN: -vicx -reu -reusize 16384
10 vxon:vpoke $100,1,2,3:r=1:if vpeek($100)<>1 or vpeek($102)<>3 then 900
15 vpoke $20014,77:if vpeek($20014)<>77 then 900
20 r=2:if vx(2)=0 then 900
25 xpoke 1000,5,6,7:if xpeek(1000)<>5 or xpeek(1002)<>7 then 900
30 blit 1,$100,1,$200,3:r=3:if vpeek($200)<>1 or vpeek($202)<>3 then 900
35 blit 2,1000,1,$300,3:if vpeek($300)<>5 or vpeek($302)<>7 then 900
40 blit 0,2049,1,$400,4:r=4:if vpeek($400)<>peek(2049) then 900
45 if vpeek($403)<>peek(2052) then 900
50 blit 1,$100,0,828,3:r=5:if peek(828)<>1 or peek(830)<>3 then 900
55 blit 1,$100,2,2000,3:if xpeek(2001)<>2 then 900
60 vpoke $240,8,9:blit 1,$100,1,$500,2,2,320,640:r=6
65 if vpeek($500)<>1 or vpeek($501)<>2 or vpeek($780)<>8 then 900
67 if vpeek($781)<>9 or vpeek($502) then 900
70 vpoke $600,9,9,9:blit 1,$100,1,$600,3,1,0,0,2:r=7
75 if vpeek($600)<>1 or vpeek($601)<>9 or vpeek($602)<>3 then 900
80 bfill 1,$700,10,5:r=8:if vpeek($700)<>5 or vpeek($709)<>5 then 900
85 if vpeek($70a) or vpeek($6ff) then 900
90 bfill 1,$800,3,6,2,100:r=9:if vpeek($802)<>6 or vpeek($866)<>6 then 900
95 if vpeek($803) or vpeek($867) or vpeek($863) then 900
100 f=peek(53323):vsync 2:r=10:if ((peek(53323)-f)and 255)<2 then 900
110 r=11:if vbusy(0) or vx(0)<>1 or vx(1)<>128 or vx(3)<>128 then 900
120 r=0
900 poke 55295,r
