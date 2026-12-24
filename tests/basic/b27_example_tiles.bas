# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# basic/examples/tiles.bas, stopped where it would VXOFF: a checkerboard
# of tile 1 (palette 1, navy, with a 4x4 square of palette 2, yellow, at
# 2-5 in the tile) and tile 2 (palette 3, teal) on a 64x32 map, scrolled to 511,255.  The screen's
# pixel (0,0) is the map's (511,255), the corner of a tile 1.
# With the frame latch (v2.1) it scrolls after VSYNC; without, from the start
# of raster line 128 (192 on PAL), once a frame.
# With the latch the last SCROLL shows from the next frame: VSYNC 2 first.
# RUN: -vicx -vicxfeat2 160
# PIXEL: 32 35 28288C
# PIXEL: 35 38 FAC828
# PIXEL: 43 46 FAC828
# PIXEL: 40 35 147864
# RUN: -vicx -vicxfeat2 160 +vicxframelatch
# PIXEL: 32 35 28288C
# PIXEL: 35 38 FAC828
# PIXEL: 43 46 FAC828
# PIXEL: 40 35 147864
# RUN: -vicx -vicxfeat2 160 +vicxframelatch -ntsc
# (NTSC: the screenshot's window starts at y 23)
# PIXEL: 32 23 28288C
# PIXEL: 35 26 FAC828
# PIXEL: 43 34 FAC828
# PIXEL: 40 23 147864
10 print chr$(147);:vxon:vmode 4
20 pal 1,40,40,140:pal 2,250,200,40:pal 3,20,120,100
30 bfill 1,$2040,64,1:bfill 1,$2052,4,2,4,8:bfill 1,$2080,64,3
40 for c=0 to 63 step 2:tile 0,c,0,1:tile 0,c+1,0,2:next
45 for c=0 to 63 step 2:tile 0,c,1,2:tile 0,c+1,1,1:next
50 for r=2 to 30 step 2:blit 1,0,1,r*128,256:next
52 if (vx(5) and 32)=0 then 60
54 vctrl peek(53320) or 64
56 for x=0 to 511:vsync:scroll 0,x,x/2:next:goto 70
60 r=53266:w=128-64*(peek(678)and1)
65 for x=0 to 511:wait r,128,128:wait r,128:wait r,w:scroll 0,x,x/2:next
70 vsync 2:poke 55295,0
