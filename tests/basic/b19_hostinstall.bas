# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# VICE's host install (-vicxbasic vxbasic.bin), without VXBASIC.PRG: the
# image is in RAM after the reset, the vectors point at it, BASIC's top is
# $9800 by the time the program runs, and the commands work.
# RUN: -vicx -vicxbasic {basic}/vxbasic.bin
10 r=1:if peek(56)<>152 or peek(52)<>152 or peek(644)<>152 then 900
20 r=2:for i=769 to 779 step 2:v=peek(i):if i=771 then v=192
25 if v<192 or v>206 then 900
30 next:r=3:if fre(0)+65536*(fre(0)<0)>36863 then 900
40 vxon:r=4:if vx(0)<>1 or $c000<>49152 then 900
50 vmode 1:plot 3,0,7:r=5:if vpeek(3)<>7 then 900
60 r=0
900 poke 55295,r
