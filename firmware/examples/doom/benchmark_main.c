/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "doom_platform.h"

#include <string.h>

extern uint8_t __doom_zone_start[], __doom_zone_end[];
extern const uint8_t __doom_whx_start[], __doom_whx_end[];

/* Tiny Doom's shared platform still requires both 320 by 168 work planes. */
static uint8_t indexed_planes[DOOM_INDEXED_PLANE_COUNT]
                             [DOOM_INDEXED_PLANE_BYTES]
    __attribute__((section(".doom_planes"), aligned(4)));
uint8_t doom_framebuffer[DOOM_VIDEO_HEIGHT * DOOM_VIDEO_WIDTH]
    __attribute__((section(".doom_framebuffer"), aligned(4)));

_Noreturn void benchmark_complete(void);
_Noreturn void benchmark_failed(void);

static uint64_t time_us(void *context)
{
    (void)context;
    /* DEMO1 advances one game tic per frame. */
    return 0;
}

static void sleep_ms(void *context, unsigned milliseconds)
{
    (void)context;
    (void)milliseconds;
}

static _Noreturn void stop(void *context, int status, const char *format,
                           va_list args)
{
    (void)context;
    (void)status;
    (void)format;
    (void)args;
    benchmark_failed();
}

void main(void)
{
    const doom_platform_t platform = {
        .zone = __doom_zone_start,
        .zone_bytes = (uintptr_t)__doom_zone_end - (uintptr_t)__doom_zone_start,
        .planes = indexed_planes,
        .whx = __doom_whx_start,
        .whx_bytes = (uintptr_t)__doom_whx_end - (uintptr_t)__doom_whx_start,
        .time_us = time_us,
        .sleep_ms = sleep_ms,
        .stop = stop,
    };
    if (!doom_platform_bind(&platform))
        benchmark_failed();

    memset(doom_framebuffer, 0, sizeof(doom_framebuffer));
    doom_start_demo();
    for (unsigned frame = 1; frame < 40; ++frame)
        if (!doom_step_demo())
            benchmark_failed();
    benchmark_complete();
}
