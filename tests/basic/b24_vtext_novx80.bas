# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# VTEXT without VX80 loaded stops with ?VX80 NOT FOUND, whichever width it
# asks for, and leaves the screen alone.
# THEN: goto 500
10 vxon
20 vtext 80
30 r=2:goto 900
500 r=1
510 read s$:if s$="" then r=0:goto 900
520 t$="":for i=1 to len(s$):c=asc(mid$(s$,i)):if c>64 and c<91 then c=c-64
530 t$=t$+chr$(c):next:f=asc(t$):n=len(t$)
540 for a=1024 to 2024-n:if peek(a)<>f then next:goto 900
550 for i=2 to n:if peek(a+i-1)<>asc(mid$(t$,i)) then 570
560 next:goto 510
570 next a:goto 900
900 poke 55295,r
1000 data "?vx80 not found  error in 20",""
