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
 */

#include <stdio.h>
#include <peekpoke.h>

#include "util.h"
#include "init.h"
#include "kawari.h"
#include "tests.h"

static unsigned char fails;

#define T(call) do { printf("%s:", #call); \
                     if (call) { printf(" FAIL\n"); fails++; } \
                     else { printf("PASS\n"); } } while (0)

void main(void)
{
    if (!enable_kawari()) {
        printf("kawari not detected\n");
        POKE(0xD7FF, 99);
        return;
    }
    POKE(VIDEO_MODE1, 0);
    if (!have_magic()) {
        printf("no magic bytes\n");
        POKE(0xD7FF, 98);
        return;
    }
#include "kt_list.h"
    POKE(VIDEO_MODE1, 0);
    POKE(0xD7FF, fails);
}
