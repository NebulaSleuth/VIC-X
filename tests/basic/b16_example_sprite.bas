# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# The design's second example: a 16x16 8-bit sprite of colour 7 (entry 7
# set to green here) moved across the screen one frame at a time; it ends at
# x = 300, y = 100 in the display window (32,35 in the screenshot).
# RUN: -vicx
# PIXEL: 332 135 00FF00
# PIXEL: 347 150 00FF00
# PIXEL: 331 135 !00FF00
# PIXEL: 348 150 !00FF00
10 print chr$(147);:vxon:vctrl 4:pal 7,0,255,0
20 bfill 1,$10000,256,7
30 sprite 0,0,100,$10000,16,16,16
40 for x=0 to 300:sprite 0,x,100:vsync:next
50 vsync 2:poke 55295,0
