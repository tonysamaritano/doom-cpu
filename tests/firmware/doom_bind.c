#include "doom_platform.h"

#include <stdio.h>

extern unsigned char __doom_zone_start[], __doom_zone_end[];

static uint8_t planes[DOOM_INDEXED_PLANE_COUNT][DOOM_INDEXED_PLANE_BYTES]
    __attribute__((section(".doom_planes"), aligned(4)));
static volatile uint16_t framebuffer[DOOM_VIDEO_HEIGHT][DOOM_VIDEO_WIDTH]
    __attribute__((section(".doom_framebuffer"), aligned(4)));
static const uint8_t whx[36]
    __attribute__((section(".doom_whx"), aligned(4), used)) = "IWHX";

static uint64_t time_us(void *context)
{
    (void)context;
    return 0;
}

static void sleep_ms(void *context, unsigned ms)
{
    (void)context;
    (void)ms;
}

static void stop(void *context, int status, const char *format, va_list args)
{
    (void)context;
    (void)status;
    (void)format;
    (void)args;
    for (;;)
    {
    }
}

static bool check_bind(void)
{
    doom_platform_t valid = {
        .zone = __doom_zone_start,
        .zone_bytes = (uintptr_t)__doom_zone_end - (uintptr_t)__doom_zone_start,
        .planes = planes,
        .whx = whx,
        .whx_bytes = sizeof(whx),
        .time_us = time_us,
        .sleep_ms = sleep_ms,
        .stop = stop,
    };

    doom_platform_t invalid = valid;
    invalid.zone_bytes--;
    if (doom_platform_bind(&invalid))
        return false;

    invalid = valid;
    invalid.planes = (void *)__doom_zone_start;
    if (doom_platform_bind(&invalid))
        return false;

    invalid = valid;
    invalid.whx = planes[0];
    planes[0][0] = 'I';
    planes[0][1] = 'W';
    planes[0][2] = 'H';
    planes[0][3] = 'X';
    if (doom_platform_bind(&invalid))
        return false;

    planes[1][DOOM_INDEXED_PLANE_BYTES - 1] = 0xff;
    return doom_platform_bind(&valid) && planes[0][0] == 0 &&
           planes[1][DOOM_INDEXED_PLANE_BYTES - 1] == 0;
}

void main(void)
{
    /* Keep the framebuffer section in this fixture's ROM layout. */
    framebuffer[0][0] = 0;
    puts(check_bind() ? "Doom bindings OK" : "Doom bindings failed");
}
