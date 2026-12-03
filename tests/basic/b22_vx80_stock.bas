# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# VX80 without VIC-X: it installs, says it needs VIC-X v2, and stays at 40
# columns; PRINT and SYS 36864 (80 columns) leave the KERNAL's screen
# working.
#
# PRG: vx80
# RUN: -sounddev dummy
10 r=1:if peek(56)<>144 then 900
20 print chr$(147);"x":r=2:if peek(1024)<>24 then 900
30 sys 36864:print "y":r=3:if peek(1064)<>25 then 900
40 r=0
900 poke 55295,r
