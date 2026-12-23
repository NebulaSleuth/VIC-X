; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; v04_id_caps - t04_id_caps again in the VICE model with every v3 feature
; switched on: CAP_FEAT $DF and CAP_BLIT $FF there, where the default set
; (VIC-X v2.0, t04) reads $9F and $DF.  The v tests are for the model only:
; on hardware t04 takes the build's own values.
;
; RUN: -vicx -vicxfeat2 255 -vicxkawari

V3_ALL = 1
.include "t04_id_caps.s"
