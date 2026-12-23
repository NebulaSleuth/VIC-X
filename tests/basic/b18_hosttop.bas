# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# A host install writes the wedge and its vectors but leaves BASIC's top of
# memory at $A000.  The tokeniser lowers MEMSIZ, FRETOP and the KERNAL's top
# to $9800 at the next typed line (the GOTO 500 here).  A top the program
# sets lower itself (POKE 56,128) is kept.
# THEN: goto 500
# THEN: goto 600
10 poke 55,0:poke 56,160:poke 51,0:poke 52,160:poke 643,0:poke 644,160:end
500 r=1:if peek(56)<>152 or peek(52)<>152 or peek(644)<>152 then 900
510 r=2:if peek(55) or peek(51) or peek(643) then 900
520 poke 56,128:end
600 r=3:if peek(56)<>128 then 900
610 r=0
900 poke 55295,r
