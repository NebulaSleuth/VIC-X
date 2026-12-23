10 rem vic-x basic: a 16x16 sprite across the screen
20 print chr$(147);:vxon:vctrl 4:pal 7,0,255,0
30 bfill 1,$10000,256,7
40 sprite 0,0,100,$10000,16,16,16
50 for x=0 to 300:sprite 0,x,100:vsync:next
60 sproff 0:vxoff
