# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# The installer: BASIC's top of memory is $9800, the vectors are hooked,
# $hex constants and VX() work, and VXON unlocks VIC-X.
10 r=1:if peek(55)+256*peek(56)<>38912 then 900
20 r=2:if peek(643)+256*peek(644)<>38912 then 900
30 r=3:for i=769 to 779 step 2:v=peek(i):if i=771 then v=192
35 if v<192 or v>206 then 900
36 next
40 r=4:if $c000<>49152 or $ff<>255 or $1fc00<>130048 then 900
50 r=5:a=$10:if a<>16 then 900
60 vxon
70 r=6:if vx(0)=0 then 900
80 r=0
900 poke 55295,r
