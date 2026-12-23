# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# The tokeniser: every keyword gets its token, nothing is crunched in quotes,
# REM or DATA, $hex digits are copied as they are (so $def is not DEF), ROM
# lines crunch as without the wedge, and PALE is PAL + E.  Lines 10-110 are
# never run; 200- compare their bytes with the DATA from line 1000.
5 goto 200
10 vxon:vxoff:vmode:vctrl:prio:wide:palsave:palfade:pal
20 layer:scroll:tile:vcls:plot:line:box:sprite
30 sproff:sprgroup:vpoke:xpoke:blit:bfill:vsync:vload
40 a=vpeek(0)+xpeek(0)+vx(0)+hit(0)+vbusy(0)
50 print"vxon":rem vxon
60 data vxon,$def
70 a$=$def+fn
80 if a then print
90 b=$1f+def
100 pale=1
110 ?vx(1)
200 r=1:read x$,y$:if x$<>"vxon" or y$<>"$def" then 900
210 p=2049:gosub 800:p=q
220 for n=10 to 110 step 10:gosub 800:r=n:if l<>n then 900
230 read b:if b<0 then 250
240 if peek(p)<>b then 900
245 p=p+1:goto 230
250 if peek(p)<>0 then 900
260 p=q:next:r=0:goto 900
800 q=peek(p)+256*peek(p+1):l=peek(p+2)+256*peek(p+3):p=p+4:return
900 poke 55295,r
1000 data 204,58,205,58,206,58,207,58,208,58,209,58,210,58
1001 data 211,58,212,-1,213,58,214,58,215,58,216,58,217,58
1002 data 218,58,219,58,220,-1,221,58,222,58,223,58,224,58
1003 data 225,58,226,58,227,58,228,-1,65,178,229,40,48,41
1004 data 170,230,40,48,41,170,231,40,48,41,170,232,40,48
1005 data 41,170,233,40,48,41,-1,153,34,86,88,79,78,34
1006 data 58,143,32,86,88,79,78,-1,131,32,86,88,79,78
1007 data 44,36,68,69,70,-1,65,36,178,36,68,69,70,170
1008 data 165,-1,139,32,65,32,167,32,153,-1,66,178,36,49
1009 data 70,170,150,-1,212,69,178,49,-1,153,231,40,49,41
1010 data -1
