# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# VLOAD a 600-byte file (three blocks through $CF00) into VRAM, skipping the
# load address (default) and not (skip 0), and into XRAM (VICE's REU).
# The bytes after the file stay as they were.
# RUN: -vicx -reu -reusize 16384
# FILE: vtest 600
10 vxon:bfill 1,$1000,700,99:vload "vtest",8,1,$1000:r=1
15 if vpeek($1000) or vpeek($1001)<>1 or vpeek($1257)<>97 then 900
20 if vpeek($1258)<>99 or vpeek($1100)<>5 then 900
30 vload "vtest",8,1,$2000,0:r=2
35 if vpeek($2000) or vpeek($2001)<>16 or vpeek($2002) then 900
37 if vpeek($2259)<>97 then 900
40 vload "vtest",8,2,5000:r=3:if xpeek(5300)<>49 or xpeek(5599)<>97 then 900
50 r=0
900 poke 55295,r
