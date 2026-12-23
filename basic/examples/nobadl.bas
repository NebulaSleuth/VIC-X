10 rem vic-x v2: no badlines while a layer covers the screen
20 print chr$(147);:vxon
30 if (vx(8) and 128)=0 then print "no no-badlines bit: vic-x v2 needed":end
40 vmode 1:for i=0 to 255:pal i,i,64,255-i:next
50 for y=0 to 199 step 8:box 0,y,319,y+7,y,1:next
60 t=ti:for i=1 to 500:next:a=ti-t
70 vctrl 49:t=ti:for i=1 to 500:next:b=ti-t:vsync:vctrl 17
80 print "with badlines   ";a;"jiffies"
90 print "without badlines";b;"jiffies"
100 get k$:if k$="" then 100
110 vxoff
