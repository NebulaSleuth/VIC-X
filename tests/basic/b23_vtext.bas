# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# VTEXT with VX80 loaded: VTEXT 80 turns layer 0 on as VX80's text layer
# (mode 208, CTRL 49) and prints there; VTEXT 40 puts layer 0 back and PRINT goes to
# the VIC-II's screen again; VTEXT 80 comes back with the screen cleared.
# VTEXT 41 stops with ?ILLEGAL QUANTITY (the check's line is typed at READY).
#
# PRG: vx80
# RUN: -vicx -vicxbasic {basic}/vxbasic.bin
# THEN: goto 500
10 vxon:m=$1e000
20 vtext 80
30 r=1:if peek(53320)<>49 or vpeek($20800)<>208 then 900
40 print chr$(147);"a":r=2:if vpeek(m)<>1 then 900
50 vtext 40
60 r=3:if peek(53320)<>0 or vpeek($20800)<>0 then 900
70 print chr$(147);"x":r=4:if peek(1024)<>24 then 900
80 vtext 80
90 r=5:if peek(53320)<>49 or vpeek(m)<>32 then 900
100 vtext 40
110 vtext 41
120 r=6:goto 900
500 r=7
510 read s$:if s$="" then r=0:goto 900
520 t$="":for i=1 to len(s$):c=asc(mid$(s$,i)):if c>64 and c<91 then c=c-64
530 t$=t$+chr$(c):next:f=asc(t$):n=len(t$)
540 for a=1024 to 2024-n:if peek(a)<>f then next:goto 900
550 for i=2 to n:if peek(a+i-1)<>asc(mid$(t$,i)) then 570
560 next:goto 510
570 next a:goto 900
900 poke 55295,r
1000 data "?illegal quantity  error in 110",""
