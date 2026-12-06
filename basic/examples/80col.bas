10 rem vic-x basic and vx80: 80 columns
20 vtext 80
30 print chr$(147);"vx80: 80 columns, typed and listed as usual"
40 for i=1 to 10:print i,i*i,i*i*i,sqr(i),2^i:next
50 print "vtext 40 goes back to 40 columns."
