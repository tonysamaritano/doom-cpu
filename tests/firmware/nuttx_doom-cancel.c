/* SPDX-License-Identifier: GPL-2.0-or-later */
#include <sched.h>

void __real_DG_DrawFrame(void);
void __wrap_DG_DrawFrame(void);

/* The first normal yield is after the opening draw. Give the equal-priority
 * shell a chance to deliver its pending kill before that first snapshot. */
void __wrap_DG_DrawFrame(void)
{
    sched_yield();
    __real_DG_DrawFrame();
}
