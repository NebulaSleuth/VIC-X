10 rem vic-x basic: what this machine has
20 print chr$(147);:vxon
30 print "vic-x version";vx(7)
40 print "vram";vx(1);"kb, xram";vx(2);"mb"
50 print "sprites";vx(3);", on a line";vx(4)
60 print "features";vx(5);", blitter";vx(6)
70 f=vx(8):print "v2 features";f
80 if f and 32 then print "- maths unit"
90 if f and 128 then print "- no-badlines bit"
