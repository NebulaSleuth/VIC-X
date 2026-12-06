# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# LIST prints the keywords back, outside quotes only.  The program clears
# the screen and stops; LIST runs at READY, then GOTO 500 looks for each
# DATA string in screen memory (check 1: one is missing).
# THEN: list 10-60
# THEN: goto 500
5 print chr$(147);:end
10 vxon:vxoff:vmode:vctrl:prio:wide:palsave:palfade:pal
20 layer:scroll:tile:vcls:plot:line:box:sprite
30 sproff:sprgroup:vpoke:xpoke:blit:bfill:vsync:vload
40 a=vpeek(0)+xpeek(0)+vx(0)+hit(0)+vbusy(0)
45 vtext 80
50 print"vxon":rem vxon
60 a$=$def+fn
500 r=1
510 read s$:if s$="" then r=0:goto 900
520 t$="":for i=1 to len(s$):c=asc(mid$(s$,i)):if c>64 and c<91 then c=c-64
530 t$=t$+chr$(c):next:f=asc(t$):n=len(t$)
540 for a=1024 to 2024-n:if peek(a)<>f then next:goto 900
550 for i=2 to n:if peek(a+i-1)<>asc(mid$(t$,i)) then 570
560 next:goto 510
570 next a:goto 900
900 poke 55295,r
1000 data "10 vxon:vxoff:vmode:vctrl:prio:wide:palsave:palfade:pal"
1010 data "20 layer:scroll:tile:vcls:plot:line:box:sprite"
1020 data "30 sproff:sprgroup:vpoke:xpoke:blit:bfill:vsync:vload"
1030 data "40 a=vpeek(0)+xpeek(0)+vx(0)+hit(0)+vbusy(0)"
1035 data "45 vtext 80"
1040 data "50 print"
1050 data "vxon"
1060 data ":rem vxon","60 a$=$def+fn",""
