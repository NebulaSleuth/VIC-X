10 rem vic-x basic: a scrolling tile layer
20 print chr$(147);:vxon:vmode 4
30 pal 1,40,40,140:pal 2,250,200,40:pal 3,20,120,100
40 bfill 1,$2040,64,1:bfill 1,$2052,4,2,4,8:bfill 1,$2080,64,3
50 for c=0 to 63 step 2:tile 0,c,0,1:tile 0,c+1,0,2:next
55 for c=0 to 63 step 2:tile 0,c,1,2:tile 0,c+1,1,1:next
60 for r=2 to 30 step 2:blit 1,0,1,r*128,256:next
65 rem start at raster 128: basic's scroll then writes in the border
70 for x=0 to 511:wait 53266,128:scroll 0,x,x/2:next
80 vxoff
