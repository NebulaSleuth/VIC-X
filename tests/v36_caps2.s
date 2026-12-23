; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Michael Hartman
;
; v36_caps2 - t36_caps2 again in the VICE model with every v3 feature
; switched on: CAP_FEAT2 $FF and CAP_FEAT bit 6 there, where the default set
; (VIC-X v2.0, t36) reads $A0 and has no Kawari front-end.  The v tests are
; for the model only: on hardware t36 takes the build's own values.
;
; RUN: -vicx -vicxfeat2 255 -vicxkawari

V3_ALL = 1
.include "t36_caps2.s"
