10 rem vic-x basic: a 256-colour bitmap
20 print chr$(147);:vxon
30 vmode 1
40 for i=0 to 255:pal i,i,255-i,128:next
50 for y=0 to 199 step 8:box 0,y,319,y+7,y,1:next
60 line 0,0,319,199,255
70 get k$:if k$="" then 70
80 vxoff
