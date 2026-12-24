10 rem vic-x basic: a scrolling tile layer
20 print chr$(147);:vxon:vmode 4
30 pal 1,40,40,140:pal 2,250,200,40:pal 3,20,120,100
40 bfill 1,$2040,64,1:bfill 1,$2052,4,2,4,8:bfill 1,$2080,64,3
50 for c=0 to 63 step 2:tile 0,c,0,1:tile 0,c+1,0,2:next
55 for c=0 to 63 step 2:tile 0,c,1,2:tile 0,c+1,1,1:next
60 for r=2 to 30 step 2:blit 1,0,1,r*128,256:next
62 rem v2.1 latches the layer setup per frame (ctrl bit 6), so a scroll
63 rem written after vsync shows from the next frame, all at once
64 if (vx(5) and 32)=0 then 70
65 vctrl peek(53320) or 64
66 for x=0 to 511:vsync:scroll 0,x,x/2:next:goto 80
70 rem v2.0: start scroll when line 128 begins (192 on pal), once a
71 rem frame: it writes about 130 lines later, in the border
72 r=53266:w=128-64*(peek(678)and1)
75 for x=0 to 511:wait r,128,128:wait r,128:wait r,w:scroll 0,x,x/2:next
80 vxoff
