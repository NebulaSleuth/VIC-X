# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# VCLS, PLOT, LINE and filled BOX at every depth, checked with VPEEK: the
# leftmost pixel is in the high bits of a byte.  VMODE 2 (4-bit, stride 160),
# 3 (8-bit double width, 160 across), 5 (hires 4-bit, 640, stride 320),
# 6 (2-bit, stride 80), 7 (hires 2-bit, stride 160), 8 (hires 1-bit, stride
# 80), 9 (1-bit, stride 40), and VMODE 1 on layer 1 (VRAM $10000).
10 vxon:vmode 2:r=1:vcls 7:if vpeek(0)<>119 or vpeek(31999)<>119 then 900
20 plot 0,0,5:plot 3,0,6:r=2:if vpeek(0)<>$57 or vpeek(1)<>$76 then 900
30 box 1,10,4,12,9,1:r=3:a=1600:if vpeek(a)<>$79 or vpeek(a+1)<>$99 then 900
35 if vpeek(a+2)<>$97 or vpeek(a+320)<>$79 or vpeek(a+480)<>$77 then 900
40 plot 320,0,1:line 318,5,330,5,2:r=4:if vpeek(959)<>$22 then 900
50 vmode 3:r=5:vcls 1:plot 159,0,4:plot 160,0,5:if vpeek(159)<>4 then 900
55 if vpeek(160)<>1 then 900
60 vmode 5:r=6:vcls 0:plot 639,0,5:plot 1,1,3:if vpeek(319)<>5 then 900
65 if vpeek(320)<>3 then 900
70 vmode 6:r=7:vcls 1:if vpeek(0)<>$55 or vpeek(15999)<>$55 then 900
75 plot 0,0,3:plot 3,0,2:r=8:if vpeek(0)<>$d6 then 900
80 box 2,1,9,1,0,1:r=9:if vpeek(80)<>$50 or vpeek(81)<>0 then 900
85 if vpeek(82)<>$05 then 900
90 vmode 7:r=10:vcls 2:plot 639,0,1:if vpeek(159)<>$a9 then 900
100 vmode 8:r=11:vcls 1:plot 0,0,0:plot 639,1,0:if vpeek(0)<>$7f then 900
105 if vpeek(159)<>$fe or vpeek(160)<>255 then 900
110 vmode 9:r=12:vcls 0:plot 9,0,1:line 0,1,15,1,1:if vpeek(1)<>$40 then 900
115 if vpeek(40)<>255 or vpeek(41)<>255 or vpeek(42)<>0 then 900
120 box 4,2,11,2,1,1:r=13:if vpeek(80)<>$0f or vpeek(81)<>$f0 then 900
130 vmode 1,1:r=14:vcls 6:plot 1,0,7:if vpeek($10001)<>7 then 900
135 if vpeek($10000)<>6 or vpeek($1f9ff)<>6 then 900
140 r=0
900 poke 55295,r
