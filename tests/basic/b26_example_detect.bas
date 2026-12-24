# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# basic/examples/detect.bas on a v2.0 build (-vicxfeat2 160, VICE's
# default) and on one without the v2 features (-vicxfeat2 0): VX(8) is 160
# and both feature lines are printed (rows 5 and 6 start with "-"), or 0 and
# neither is.
# RUN: -vicx -vicxfeat2 160
# RUN: -vicx -vicxfeat2 0
10 print chr$(147);:vxon
20 print "vic-x version";vx(7)
30 print "vram";vx(1);"kb, xram";vx(2);"mb"
40 print "sprites";vx(3);", on a line";vx(4)
50 print "features";vx(5);", blitter";vx(6)
60 f=vx(8):print "v2 features";f
70 if f and 32 then print "- maths unit"
80 if f and 128 then print "- no-badlines bit"
90 r=1:if vx(7)<>2 then 900
100 r=2:m=(peek(1224)=45)+(peek(1264)=45):if f=160 and m=-2 then r=0
110 if f=0 and m=0 then r=0
900 poke 55295,r
