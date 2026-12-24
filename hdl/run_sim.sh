#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Michael Hartman
#
# Simulate the VIC-X block with GHDL.  Run from the UCRT64 shell:
#   C:\msys64\usr\bin\bash.exe -lc "hdl/run_sim.sh"   (MSYSTEM=UCRT64, CHERE_INVOKING=1)
# Exits 0 when every testbench passes.  Each testbench runs with VRAM in
# block RAM, then with external VRAM behind a memory model: step 1 at C64
# speed against random waits, step 2 against the SDRAM controller's slots,
# also with the REU holding its slot, and with the DMA engine copying all
# frame long while the window starts early in the line.  The Kawari
# front-end's testbench runs with it and without it, and four others run
# again with it built (CAP_FEAT bit 6) and locked.  The shared layer engine
# runs beside two single layers, and the block's testbenches again with it.
set -e
cd "$(dirname "$0")"
mkdir -p build
cd build
GHDL="ghdl"
FLAGS="--std=08 --workdir=. -frelaxed"
$GHDL -a $FLAGS ../vicx_layer.vhd ../vicx_layers.vhd ../vicx_sprites.vhd ../vicx.vhd
status=0
run() {
    echo "== $*"
    if ! $GHDL -r $FLAGS "$@" --assert-level=failure; then
        status=1
    fi
}
# a run that must fail: it shows a check can catch what it is there for
run_fail() {
    echo "== (must fail) $*"
    if $GHDL -r $FLAGS "$@" --assert-level=failure >/dev/null 2>&1; then
        echo "FAIL: it passed"
        status=1
    fi
}
# a run that must fail on port reads that found no data ready, and on nothing else
# a run that must fail on its pixels, and on nothing else
run_fail_pixels() {
    echo "== (must fail: pixels) $*"
    if out=$($GHDL -r $FLAGS "$@" --assert-level=failure 2>&1); then
        echo "FAIL: it passed"
        status=1
    else
        case "$out" in
            *"FAIL: CAP"*) echo "FAIL: it failed on a capability register, not only on pixels"; status=1 ;;
            *"FAIL: line "*) ;;
            *) echo "FAIL: it failed, but not on pixels"; status=1 ;;
        esac
    fi
}
run_fail_miss() {
    echo "== (must fail: port reads miss) $*"
    if out=$($GHDL -r $FLAGS "$@" --assert-level=failure 2>&1); then
        echo "FAIL: it passed"
        status=1
    else
        case "$out" in
            *"port reads found no data ready"*) ;;
            *) echo "FAIL: it failed, but not on port reads that found no data"; status=1 ;;
        esac
    fi
}
for tb in ../tb/tb_*.vhd; do
    name=$(basename "$tb" .vhd)
    $GHDL -a $FLAGS "$tb"
    $GHDL -e $FLAGS "$name"
    run "$name"
done
run tb_vicx_dma -gPIX=true
run tb_vicx_step1 -gEXT=true -gGAP=128 -gMAXLAT=16
run tb_vicx_step1 -gEXT=true -gGAP=128 -gMAXLAT=40
run_fail tb_vicx_step1 -gEXT=true -gGAP=128 -gMAXLAT=16 -gDROP=true
# a memory slower than the CPU's reads: they miss, unless the CPU is held by port_rdy
run_fail_miss tb_vicx_step1 -gEXT=true -gGAP=128 -gMAXLAT=200
run tb_vicx_step1 -gEXT=true -gGAP=128 -gMAXLAT=200 -gPWAIT=true
# a turbo CPU: accesses a C64 cycle apart
run_fail_miss tb_vicx_step1 -gEXT=true -gGAP=32 -gMAXLAT=40
run tb_vicx_step1 -gEXT=true -gGAP=32 -gMAXLAT=40 -gPWAIT=true
run tb_vicx_step2 -gEXT=true
run tb_vicx_step2 -gEXT=true -gREU=true
run tb_vicx_step2 -gEXT=true -gDMA=true -gWX=40
run tb_vicx_step2 -gOPQ=true
run tb_vicx_step2 -gEXT=true -gOPQ=true
run tb_vicx_step2 -gHIRES=true
run tb_vicx_step2 -gEXT=true -gHIRES=true
run tb_vicx_step2 -gEXT=true -gREU=true -gDMA=true -gWX=40 -gHIRES=true
run tb_vicx_step2 -gBMP2=true
run tb_vicx_step2 -gEXT=true -gBMP2=true -gOPQ=true
run tb_vicx_step2 -gEXT=true -gBMP2=true -gHIRES=true
run tb_vicx_step2 -gEXT=true -gREU=true -gDMA=true -gWX=40 -gHIRES=true -gBMP2=true -gOPQ=true
run tb_vicx_step2 -gTEXT=true
run tb_vicx_step2 -gEXT=true -gTEXT=true -gHIRES=true -gOPQ=true
run tb_vicx_step2 -gEXT=true -gREU=true -gDMA=true -gWX=40 -gHIRES=true -gBMP2=true -gOPQ=true -gTEXT=true
# v2.1 frame latch
run tb_vicx_v2 -gFLAT=true
run tb_vicx_step2 -gFLAT=true
run tb_vicx_step2 -gEXT=true -gREU=true -gDMA=true -gWX=40 -gFLAT=true
run_fail_pixels tb_vicx_step2 -gFLAT=true -gNOFLAT_DUT=true
run tb_vicx_step3 -gEXT=true
run tb_vicx_step3 -gOPQ=true
run tb_vicx_step3 -gEXT=true -gOPQ=true
run tb_vicx_step3 -gHIRES=true
run tb_vicx_step3 -gEXT=true -gHIRES=true
run tb_vicx_step4 -gEXT=true
run tb_vicx_step4 -gNENT=64 -gNLINE=16
run tb_vicx_step4 -gEXT=true -gNENT=64 -gNLINE=16
# 128 entries with 16 a line: the Commodore 64 Ultimate's sizes since v2.0
run tb_vicx_step4 -gEXT=true -gNENT=128 -gNLINE=16
run tb_vicx_wide -gEXT=true
run tb_vicx_v2 -gEXT=true -gGAP=128 -gMAXLAT=16
run tb_vicx_v2 -gEXT=true -gGAP=128 -gMAXLAT=40
run tb_vicx_v2 -gNOBADL=false
# a turbo CPU reading through the offset copies: port_rdy holds those reads too
run_fail_miss tb_vicx_v2 -gEXT=true -gGAP=32 -gMAXLAT=40
run tb_vicx_v2 -gEXT=true -gGAP=32 -gMAXLAT=40 -gPWAIT=true
# the Kawari front-end: left out, and built but locked under the others
run tb_vicx_kawari -gKW=false
run tb_vicx_kawari -gGAP=128
run tb_vicx_v2 -gKW=true
run tb_vicx_v2 -gEXT=true -gGAP=128 -gMAXLAT=40 -gKW=true
run tb_vicx_dma -gPIX=true -gKW=true
run tb_vicx_step2 -gEXT=true -gREU=true -gDMA=true -gWX=40 -gHIRES=true -gBMP2=true -gOPQ=true -gTEXT=true -gKW=true
run tb_vicx_wide -gEXT=true -gKW=true
# the DMA engine without the scaled copy's start fractions (CAP_BLIT bit 6),
# and a reference that expects them from such a build, which must fail
run tb_vicx_dma -gFRAC=false -gREF_FRAC=false
run tb_vicx_dma -gPIX=true -gFRAC=false -gREF_FRAC=false
run_fail tb_vicx_dma -gFRAC=false
# a build without the fault bit and protected lists (CAP_BLIT bit 7)
run tb_vicx_dma -gFAULT=false
run tb_vicx_dma -gPIX=true -gFAULT=false
# the wide window in an NTSC frame (263 lines)
run tb_vicx_wide -gLINES=263
run tb_vicx_wide -gEXT=true -gLINES=263
# both layers from the shared engine (LAYER_SHARED, vicx_layers).  Its own
# testbench ran above: beside two vicx_layer on random lines, with the
# MiSTer's memory slots, where no pixel may be late.  Here with tile rows
# that lie across blocks, where both sides have late pixels, and then the
# block's testbenches with it
run tb_vicx_layers -gODD=true -gMAXLATE=1000000 -gSEED=4
run tb_vicx_step2 -gLSHARED=true
run tb_vicx_step2 -gEXT=true -gLSHARED=true
run tb_vicx_step2 -gEXT=true -gREU=true -gLSHARED=true
run tb_vicx_step2 -gEXT=true -gREU=true -gDMA=true -gWX=40 -gLSHARED=true -gFLAT=true
run tb_vicx_step2 -gEXT=true -gREU=true -gDMA=true -gWX=40 -gHIRES=true -gBMP2=true -gOPQ=true -gTEXT=true -gLSHARED=true
run tb_vicx_step2 -gEXT=true -gREU=true -gDMA=true -gWX=40 -gHIRES=true -gBMP2=true -gOPQ=true -gTEXT=true -gKW=true -gLSHARED=true
run tb_vicx_step3 -gLSHARED=true
run tb_vicx_step3 -gEXT=true -gHIRES=true -gLSHARED=true
run tb_vicx_v2 -gEXT=true -gGAP=128 -gMAXLAT=40 -gLSHARED=true
run tb_vicx_wide -gEXT=true -gLSHARED=true
run tb_vicx_step4 -gEXT=true -gLSHARED=true
run tb_vicx_step4 -gEXT=true -gNENT=128 -gNLINE=16 -gLSHARED=true
run tb_vicx_kawari -gGAP=128 -gLSHARED=true
exit $status
