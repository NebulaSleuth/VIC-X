10 rem vic-x basic: fade the palette out and back
20 print chr$(147);:vxon:vmode 1:vcls 1:pal 1,200,100,50
30 palsave
40 for l=16 to 0 step -1:palfade 0,255,l:vsync 2:next
50 for l=0 to 16:palfade 0,255,l:vsync 2:next
60 vxoff
