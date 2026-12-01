# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# The design's first example: a 256-colour bitmap of filled boxes and a
# diagonal line (window at 32,35 in the screenshot; the text screen is
# cleared so it does not cover the layer).  Box row y has colour y, palette
# entry i is (i, 255-i, 128); the line is colour 255.  Colour 0 is
# transparent, so the first box row shows the backdrop.
# RUN: -vicx
# PIXEL: 232 135 609F80
# PIXEL: 40 234 C03F80
# PIXEL: 32 35 FF0080
# PIXEL: 351 234 FF0080
# PIXEL: 33 44 08F780
10 print chr$(147);:vxon
20 vmode 1
30 for i=0 to 255:pal i,i,255-i,128:next
40 for y=0 to 199 step 8:box 0,y,319,y+7,y,1:next
50 line 0,0,319,199,255
60 poke 55295,0
