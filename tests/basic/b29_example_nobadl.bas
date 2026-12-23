# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# basic/examples/nobadl.bas, stopped before its key wait: the loop takes
# fewer jiffies with CTRL bit 5 set than without, and the bitmap (box row
# y in palette entry y = (y, 64, 255-y)) shows again with the text over it.
# RUN: -vicx -vicxfeat2 160
# PIXEL: 232 135 60409F
10 print chr$(147);:vxon
20 if (vx(8) and 128)=0 then print "no no-badlines bit: vic-x v2 needed":end
30 vmode 1:for i=0 to 255:pal i,i,64,255-i:next
40 for y=0 to 199 step 8:box 0,y,319,y+7,y,1:next
50 t=ti:for i=1 to 500:next:a=ti-t
60 vctrl 49:t=ti:for i=1 to 500:next:b=ti-t:vsync:vctrl 17
70 print "with badlines   ";a;"jiffies"
80 print "without badlines";b;"jiffies"
90 r=1:if b<a and peek(53320)=17 then r=0
100 poke 55295,r
