10 rem vic-x v2: the maths unit, through poke and peek
20 print chr$(147);:vxon
30 if (vx(8) and 32)=0 then print "no maths unit: vic-x v2 needed":end
40 a=999:b=1000:o=0:gosub 1000
50 print a;"*";b;"=";r+65536*s
60 a=50000:b=7:o=2:gosub 1000
70 print a;"/";b;"=";r;"remainder";s
80 a=100:b=0:o=2:gosub 1000
90 if peek(53349) and 1 then print a;"/";b;": divide by zero"
100 end
1000 rem a and b (0-65535) and operation o into the unit, results r and s
1010 poke 53345,a-int(a/256)*256:poke 53346,int(a/256)
1020 poke 53347,b-int(b/256)*256:poke 53348,int(b/256)
1030 poke 53349,o
1040 r=peek(53350)+256*peek(53351):s=peek(53352)+256*peek(53353):return
