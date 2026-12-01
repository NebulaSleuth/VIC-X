# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# Lines with only ROM keywords crunch to exactly the bytes stock BASIC gives
# (taken from an x64sc run without the wedge): all 76 keywords, the ROM's
# abbreviations (lI, pR, sP, pO, gO, ?), and everyday lines.  The keyboard
# buffer types upper case as shifted letters, so lI is L, shifted I.
5 goto 200
10 end:for:next:input#:input:dim:read:let:goto:run:if:restore:gosub:return
11 stop:on:wait:load:save:verify:def:poke:print#:print:cont:list:clr:cmd
12 sys:open:close:get:new:tab(:to:fn:spc(:then:not:step:+:-:*:/:^:and:or:>:=:<
13 sgn:int:abs:usr:fre:pos:sqr:rnd:log:exp:cos:sin:tan:atn:peek:len:str$:val
14 asc:chr$:left$:right$:mid$:go
15 lI:pR:sP(1):pO:gO:?:fnA(1)
20 for i=1 to 10 step 2:print i;tab(5);:next i
21 if a$<>"" then goto 100
22 x=peek(53280)and 15 or 3:ti$="000000":st=1
23 print#1,"hi":close 1:on x gosub 100,200
24 def fna(x)=x*2:print fna(3):a=asc(mid$(b$,2,1))+len(left$(c$,1))
25 wait 198,1:poke 198,0:get k$:if k$="" then 30
26 sys 64738:rem reset vxon box
27 data 1,2,"three",vxon,$def
28 print "vxon box";:x$=chr$(34)+"line"
29 a=$c000+1:b=a/$10
200 read a,b,c$,d$,e$:p=2049:gosub 800:p=q
210 read n:if n<0 then r=0:goto 900
220 gosub 800:r=n:if l<>n then 900
230 read b:if b<0 then 250
240 if peek(p)<>b then 900
245 p=p+1:goto 230
250 if peek(p)<>0 then 900
260 p=q:goto 210
800 q=peek(p)+256*peek(p+1):l=peek(p+2)+256*peek(p+3):p=p+4:return
900 poke 55295,r
1000 data 10,128,58,129,58,130,58,132,58,133,58,134,58,135
1001 data 58,136,58,137,58,138,58,139,58,140,58,141,58,142
1002 data -1,11,144,58,145,58,146,58,147,58,148,58,149,58
1003 data 150,58,151,58,152,58,153,58,154,58,155,58,156,58
1004 data 157,-1,12,158,58,159,58,160,58,161,58,162,58,163
1005 data 58,164,58,165,58,166,58,167,58,168,58,169,58,170
1006 data 58,171,58,172,58,173,58,174,58,175,58,176,58,177
1007 data 58,178,58,179,-1,13,180,58,181,58,182,58,183,58
1008 data 184,58,185,58,186,58,187,58,188,58,189,58,190,58
1009 data 191,58,192,58,193,58,194,58,195,58,196,58,197,-1
1010 data 14,198,58,199,58,200,58,201,58,202,58,203,-1,15
1011 data 155,58,152,58,166,40,49,41,58,151,58,137,58,153
1012 data 58,165,40,49,41,-1,20,129,32,73,178,49,32,164
1013 data 32,49,48,32,169,32,50,58,153,32,73,59,163,53
1014 data 41,59,58,130,32,73,-1,21,139,32,65,36,179,177
1015 data 34,34,32,167,32,137,32,49,48,48,-1,22,88,178
1016 data 194,40,53,51,50,56,48,41,175,32,49,53,32,176
1017 data 32,51,58,84,73,36,178,34,48,48,48,48,48,48
1018 data 34,58,83,84,178,49,-1,23,152,49,44,34,72,73
1019 data 34,58,160,32,49,58,145,32,88,32,141,32,49,48
1020 data 48,44,50,48,48,-1,24,150,32,165,65,40,88,41
1021 data 178,88,172,50,58,153,32,165,65,40,51,41,58,65
1022 data 178,198,40,202,40,66,36,44,50,44,49,41,41,170
1023 data 195,40,200,40,67,36,44,49,41,41,-1,25,146,32
1024 data 49,57,56,44,49,58,151,32,49,57,56,44,48,58
1025 data 161,32,75,36,58,139,32,75,36,178,34,34,32,167
1026 data 32,51,48,-1,26,158,32,54,52,55,51,56,58,143
1027 data 32,82,69,83,69,84,32,86,88,79,78,32,66,79
1028 data 88,-1,27,131,32,49,44,50,44,34,84,72,82,69
1029 data 69,34,44,86,88,79,78,44,36,68,69,70,-1,28
1030 data 153,32,34,86,88,79,78,32,66,79,88,34,59,58
1031 data 88,36,178,199,40,51,52,41,170,34,76,73,78,69
1032 data 34,-1,29,65,178,36,67,48,48,48,170,49,58,66
1033 data 178,65,173,36,49,48,-1,-2
