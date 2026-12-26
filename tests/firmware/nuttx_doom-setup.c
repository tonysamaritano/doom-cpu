/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "buttons.h"
#include "game.h"

#include <stdio.h>
#include <string.h>
#include <unistd.h>

extern unsigned char __data_load[], __data_start[], __early_data_start[];
extern unsigned char __bss_start[], __early_bss_start[];
void __real_doom_prepare_memory(void);
void *__real_memcpy(void *dst, const void *src, size_t count);
int __real_doom_run(void);

// Both probes belong to this deferred object. Select the fault or pause
// using only early state so a skipped copy cannot change the test mode.
static volatile unsigned initialized = 17;
static volatile unsigned cleared;

static void pause_for_kill(const char *message)
{
    puts(message);
    usleep(500000);
}

void __wrap_doom_prepare_memory(void)
{
    unsigned mode = rd32_buttons_flush().held;
    if (mode == 1)
        pause_for_kill("Before setup");
    if (mode != 4)
        __real_doom_prepare_memory();
}

void *__wrap_memcpy(void *dst, const void *src, size_t count)
{
    void *result = __real_memcpy(dst, src, count);
    if (dst == __data_start && rd32_buttons_flush().held == 2 &&
        initialized == 17 && cleared != 0)
        pause_for_kill("Before clear");
    return result;
}

static bool prepared(void)
{
    size_t size = (uintptr_t)__early_data_start - (uintptr_t)__data_start;
    if (memcmp(__data_start, __data_load, size))
        return false;
    for (uintptr_t p = (uintptr_t)__bss_start; p < (uintptr_t)__early_bss_start;
         ++p)
        if (*(unsigned char *)p)
            return false;
    return true;
}

int __wrap_doom_run(void)
{
    if (!prepared())
    {
        puts("Uninitialized game");
        for (;;)
        {
        }
    }
    pause_for_kill("After setup");
    return __real_doom_run();
}
