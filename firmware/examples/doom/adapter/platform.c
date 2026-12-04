/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "doom_platform.h"

#include "d_event.h"
#include "doom_shortptr.h"
#include "i_input.h"
#include "i_system.h"
#include "i_timer.h"

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct exit_handler
{
    struct exit_handler *previous;
    atexit_func_t run;
    boolean run_on_error;
} exit_handler_t;

static doom_platform_t host;
static exit_handler_t *exit_handlers;
uint8_t (*frame_buffer)[DOOM_INDEXED_PLANE_BYTES];

static bool spans_overlap(uintptr_t first, size_t first_bytes, uintptr_t second,
                          size_t second_bytes)
{
    if (first <= second)
        return second - first < first_bytes;
    return first - second < second_bytes;
}

bool doom_platform_bind(const doom_platform_t *platform)
{
    if (frame_buffer || !platform || !platform->zone || !platform->planes ||
        !platform->whx || !platform->time_us || !platform->sleep_ms ||
        !platform->stop || platform->zone_bytes < 8192 ||
        platform->zone_bytes > INT_MAX || platform->whx_bytes < 36 ||
        platform->whx_bytes > UINT_MAX)
        return false;

    uintptr_t zone = (uintptr_t)platform->zone;
    uintptr_t base = (uintptr_t)__doom_shortptr_base;
    uintptr_t end = (uintptr_t)__doom_shortptr_end;
    uintptr_t planes = (uintptr_t)platform->planes;
    uintptr_t whx = (uintptr_t)platform->whx;
    size_t plane_bytes = sizeof(*platform->planes) * DOOM_INDEXED_PLANE_COUNT;
    /* The compact zone allocator rounds block sizes up to four-byte units. */
    if ((zone | platform->zone_bytes | planes | whx) & 3u || zone <= base ||
        zone >= end || platform->zone_bytes > end - zone ||
        (zone - base + platform->zone_bytes - 1u) / 4u > UINT16_MAX ||
        plane_bytes - 1u > UINTPTR_MAX - planes ||
        platform->whx_bytes - 1u > UINTPTR_MAX - whx ||
        spans_overlap(zone, platform->zone_bytes, planes, plane_bytes) ||
        spans_overlap(zone, platform->zone_bytes, whx, platform->whx_bytes) ||
        spans_overlap(planes, plane_bytes, whx, platform->whx_bytes) ||
        memcmp(platform->whx, "IWHX", 4) != 0)
        return false;

    host = *platform;
    frame_buffer = host.planes;
    memset(frame_buffer, 0, plane_bytes);
    return true;
}

const uint8_t *doom_platform_whx(size_t *size)
{
    *size = host.whx_bytes;
    return host.whx;
}

void doom_platform_service(void)
{
    if (host.service)
        host.service(host.context);
}

void I_Init(void)
{
    if (!frame_buffer)
        I_Error("Doom platform bindings are missing");
}

byte *I_ZoneBase(int *size)
{
    if (!host.zone)
        I_Error("Doom zone is missing");
    *size = (int)host.zone_bytes;
    return host.zone;
}

void I_GetEvent(void)
{
    doom_key_event_t key;
    while (host.poll_key && host.poll_key(host.context, &key))
    {
        event_t event = {
            .type = key.pressed ? ev_keydown : ev_keyup,
            .data1 = key.key,
            .data2 = key.pressed ? key.character : 0,
            .data3 = key.pressed ? key.character : 0,
        };
        D_PostEvent(&event);
    }
    doom_platform_service();
}

void I_BindInputVariables(void)
{
}

/* The key-event callback supplies text without an on-screen keyboard. */
void I_StartTextInput(int x1, int y1, int x2, int y2)
{
    (void)x1;
    (void)y1;
    (void)x2;
    (void)y2;
}

void I_StopTextInput(void)
{
}

void I_Tactile(int on, int off, int total)
{
    (void)on;
    (void)off;
    (void)total;
}

void I_InitTimer(void)
{
}

int I_GetTime(void)
{
    uint64_t milliseconds = host.time_us(host.context) / 1000u;
    return (int)(milliseconds * TICRATE / 1000u);
}

int I_GetTimeMS(void)
{
    return (int)(host.time_us(host.context) / 1000u);
}

void I_Sleep(int ms)
{
    if (ms > 0)
        host.sleep_ms(host.context, (unsigned)ms);
}

void I_WaitVBL(int count)
{
    if (count > 0)
        host.sleep_ms(host.context, (uint64_t)count * 1000u / 70u);
}

static _Noreturn void stop_engine(int status, const char *format, va_list args)
{
    while (exit_handlers)
    {
        exit_handler_t *handler = exit_handlers;
        exit_handlers = handler->previous;
        if (!status || handler->run_on_error)
            handler->run();
        free(handler);
    }
    if (host.stop)
        host.stop(host.context, status, format, args);
    abort();
}

static _Noreturn void stop_with_message(int status, const char *format, ...)
{
    va_list args;
    va_start(args, format);
    stop_engine(status, format, args);
}

void I_AtExit(atexit_func_t func, boolean run_on_error)
{
    exit_handler_t *handler = malloc(sizeof(*handler));
    if (!handler)
        I_Error("Unable to register Doom exit handler");
    *handler = (exit_handler_t){exit_handlers, func, run_on_error};
    exit_handlers = handler;
}

void I_Quit(void)
{
    stop_with_message(0, "Doom exited");
}

void I_Error(const char *format, ...)
{
    va_list args;
    va_start(args, format);
    stop_engine(1, format, args);
}

void panic(const char *format, ...)
{
    va_list args;
    va_start(args, format);
    stop_engine(1, format, args);
}

void *I_Realloc(void *ptr, size_t size)
{
    void *result = realloc(ptr, size);
    if (size && !result)
        I_Error("Doom reallocation failed for %zu bytes", size);
    return result;
}

boolean I_ConsoleStdout(void)
{
    return false;
}

void I_PrintBanner(const char *text)
{
    puts(text);
}

void I_PrintDivider(void)
{
    puts("====================================================================="
         "======");
}

void I_PrintStartupBanner(const char *game)
{
    I_PrintDivider();
    I_PrintBanner(game);
    I_PrintDivider();
}

boolean I_GetMemoryValue(unsigned int offset, void *value, int size)
{
    /* Preserve Tiny Doom's DOS 6.22 null-sector compatibility bytes. */
    static const byte low_memory[] = {0x57, 0x92, 0x19, 0,    0xf4,
                                      0x06, 0x70, 0,    0x16, 0};
    if (!value || (size != 1 && size != 2 && size != 4) ||
        offset > sizeof(low_memory) ||
        (size_t)size > sizeof(low_memory) - offset)
        return false;
    memcpy(value, low_memory + offset, (size_t)size);
    return true;
}
