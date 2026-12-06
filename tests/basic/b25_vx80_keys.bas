# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# VX80's two keys, entered where the KERNAL hands them on (VICE's keyboard
# buffer can't hold C= or RESTORE):
# - C= F1: the stub at 828 sets the scan's result (SHFLAG 2 = C=, SFDX 4 =
#   F1, LSTX the key before it) and calls the KEYLOG vector as SCNKEY does,
#   with interrupts off.  The next PRINT swaps 80 and 40 columns (the PRG
#   starts at 80); a key still held (LSTX 4) does nothing.
# - RUN/STOP-RESTORE: SYS 65126 ($FE66) is where the NMI handler goes once
#   it has seen STOP.  The KERNAL puts back CHRIN, CHROUT and KEYLOG and
#   clears its screen; at READY, VX80's IMAIN takes VIC-X back to 40
#   columns and hooks again.  GOTO 500 (typed after RUN) checks that.
#
# PRG: vx80
# RUN: -vicx -vicxbasic {basic}/vxbasic.bin
# THEN: goto 500
10 vxon:m=$1e000:h=peek(807):k=peek(656)
20 for i=0 to 27:read d:poke 828+i,d:next
30 sys 828:print chr$(147);"a"
40 r=1:if peek(53320)<>0 or vpeek($20800)<>0 or peek(1024)<>1 then 900
50 sys 828:print "b"
60 r=2:if peek(53320)<>49 or vpeek($20800)<>208 or vpeek(m)<>2 then 900
70 poke 842,4:sys 828:print "c"
80 r=3:if peek(53320)<>49 or vpeek(m+80)<>3 then 900
90 r=4:poke 842,64
110 r=5:sys 65126
500 r=6:if peek(53320)<>0 or vpeek($20800)<>0 then 900
510 r=7:if peek(807)<>h or peek(656)<>k then 900
520 print chr$(147);"x":r=8:if peek(1024)<>24 then 900
530 r=0
900 poke 55295,r
1000 data 120,165,198,72,169,2,141,141,2,169,4,133,203,169,64,133,197
1010 data 32,85,3,104,133,198,88,96,108,143,2
