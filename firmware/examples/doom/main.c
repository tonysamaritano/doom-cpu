/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "doom_platform.h"

#include <stdio.h>

extern uint8_t __doom_zone_start[], __doom_zone_end[];
extern const uint8_t __doom_whx_start[], __doom_whx_end[];

static uint8_t indexed_planes[DOOM_INDEXED_PLANE_COUNT]
                             [DOOM_INDEXED_PLANE_BYTES]
    __attribute__((section(".doom_planes"), aligned(4)));
uint16_t doom_framebuffer[DOOM_VIDEO_HEIGHT][DOOM_VIDEO_WIDTH]
    __attribute__((section(".doom_framebuffer"), aligned(4)));

extern void lcd_init(void);
extern void lcd_begin(const void *pixels, unsigned bytes);
extern unsigned lcd_finish(void);

static uint64_t time_us(void *context)
{
    (void)context;
    /* The engine advances one game tic per frame. */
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
    char message[160];
    vsnprintf(message, sizeof(message), format, args);
    printf("DOOM STOP %d: %s\n", status, message);
    for (;;)
    {
    }
}

static bool begin_present(void)
{
    if (!doom_video_begin())
    {
        puts("DOOM ERROR: no frame submitted");
        return false;
    }
    for (unsigned y = 0; y < DOOM_VIDEO_HEIGHT; ++y)
    {
        if (!doom_video_row(y, doom_framebuffer[y]))
        {
            puts("DOOM ERROR: incomplete video frame");
            return false;
        }
    }
    doom_video_end();
    lcd_begin(doom_framebuffer, sizeof(doom_framebuffer));
    return true;
}

static bool finish_present(void)
{
    enum
    {
        DMA_DONE = 2
    };
    if (lcd_finish() == DMA_DONE)
        return true;
    puts("DOOM ERROR: LCD DMA transfer failed");
    return false;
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
    {
        puts("DOOM ERROR: invalid platform layout or WHX");
        return;
    }

    lcd_init();
#ifdef DOOM_PLAY_DEMO
    doom_start_demo();
    unsigned frame = 0;
    bool more;
    do
    {
        if (!begin_present())
            return;
        /* Render the next indexed frame while DMA owns the RGB buffer. */
        more = doom_step_demo();
        if (!finish_present())
            return;
        if (++frame == 8)
            puts("DEMO1 FRAME 8");
    } while (more);
    puts("DEMO1 COMPLETE");
#else
    doom_start_e1m1();
    if (begin_present() && finish_present())
        puts("DOOM E1M1 FRAME READY");
#endif
}
