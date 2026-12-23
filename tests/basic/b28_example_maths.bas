# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# basic/examples/maths.bas with its results kept: 999*1000 = 999000,
# 50000/7 = 7142 remainder 6, and 100/0 sets MATH_OP bit 0 with quotient
# 65535 and remainder 100.  Without the maths unit (-vicxfeat2 0) it stops
# at line 30 with its message (row 0 starts with "n").
# RUN: -vicx -vicxfeat2 160
# RUN: -vicx -vicxfeat2 0
# THEN: goto 800
10 print chr$(147);:vxon
20 e=1
30 if (vx(8) and 32)=0 then print "no maths unit: vic-x v2 needed":end
40 a=999:b=1000:o=0:gosub 1000
50 print a;"*";b;"=";r+65536*s:p=r+65536*s
60 a=50000:b=7:o=2:gosub 1000
70 print a;"/";b;"=";r;"remainder";s:q=r:m=s
80 a=100:b=0:o=2:gosub 1000
90 if peek(53349) and 1 then print a;"/";b;": divide by zero":z=1
100 e=0:if p<>999000 then e=2
110 if q<>7142 or m<>6 then e=3
120 if z<>1 or r<>65535 or s<>100 then e=4
130 poke 55295,e
800 if e=1 and peek(1024)=14 then poke 55295,0
810 poke 55295,1
1000 rem a and b (0-65535) and operation o into the unit, results r and s
1010 poke 53345,a-int(a/256)*256:poke 53346,int(a/256)
1020 poke 53347,b-int(b/256)*256:poke 53348,int(b/256)
1030 poke 53349,o
1040 r=peek(53350)+256*peek(53351):s=peek(53352)+256*peek(53353):return
