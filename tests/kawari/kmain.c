/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Michael Hartman
 *
 * kmain.c - runs some of VIC-II Kawari's own self-checking tests on VIC-X's
 * Kawari front-end (notes/v2-plan.md section 8.8), in place of their menu.
 * Built by tests/run-kawari.py with the test files from
 * ../vicii-kawari/disks/util; kt_list.h, written by the runner, holds the
 * T(...) lines for one program.  Prints each test as Kawari's RUN_TEST
 * does, then writes the number of failures to VICE's debug cartridge
 * ($D7FF): 0 is a pass.  97-99 mean the tests could not start.
 *
 * Built with KW_HW for hardware (tests/hw/run_kawari_mister.py): spaces go
 * in the KERNAL's keyboard buffer for the tests that wait for a key, and
 * the border ends green when the count of failures is KW_EXPECT, red if
 * not (yellow if the tests could not start).  Palette entries 2, 5 and 7
 * are set to red, green and yellow first, since some tests change the
 * palette.
 */

#include <stdio.h>
#include <peekpoke.h>

#include "util.h"
#include "init.h"
#include "kawari.h"
#include "tests.h"

static unsigned char fails;

#ifdef KW_HW
/* palette entry c to r, g, b (0-63) through the overlay */
static void pal(unsigned char c, unsigned char r, unsigned char g, unsigned char b)
{
    POKE(VIDEO_MEM_FLAGS, VMEM_FLAG_REGS_BIT);
    POKE(VIDEO_MEM_1_IDX, 0);
    POKE(VIDEO_MEM_1_HI, 0);
    POKE(VIDEO_MEM_1_LO, 0x40 + c * 4);
    POKE(VIDEO_MEM_1_VAL, r);
    POKE(VIDEO_MEM_1_LO, 0x41 + c * 4);
    POKE(VIDEO_MEM_1_VAL, g);
    POKE(VIDEO_MEM_1_LO, 0x42 + c * 4);
    POKE(VIDEO_MEM_1_VAL, b);
    POKE(VIDEO_MEM_FLAGS, 0);
}

static void result(unsigned char colour)
{
    pal(2, 63, 0, 0);
    pal(5, 0, 63, 0);
    pal(7, 63, 63, 0);
    POKE(0xD020, colour);
}
#define RESULT(n) result((n) == KW_EXPECT ? 5 : 2)
#define NOSTART(n) POKE(0xD020, 7)
#else
#define RESULT(n) POKE(0xD7FF, (n))
#define NOSTART(n) POKE(0xD7FF, (n))
#endif

#define T(call) do { printf("%s:", #call); \
                     if (call) { printf(" FAIL\n"); fails++; } \
                     else { printf("PASS\n"); } } while (0)

void main(void)
{
#ifdef KW_HW
    unsigned char i;
    for (i = 0; i < 8; ++i) {
        POKE(0x0277 + i, ' ');
    }
    POKE(0xC6, 8);
#endif
    if (!enable_kawari()) {
        printf("kawari not detected\n");
        NOSTART(99);
        return;
    }
    POKE(VIDEO_MODE1, 0);
    if (!have_magic()) {
        printf("no magic bytes\n");
        NOSTART(98);
        return;
    }
#include "kt_list.h"
    POKE(VIDEO_MODE1, 0);
    RESULT(fails);
}
