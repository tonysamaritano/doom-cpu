/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once
#include <stddef.h>
#include <stdint.h>

struct game_image
{
    const uint8_t *bytes;
    size_t size;
    const char *name;
};

static inline struct game_image builtin_image(void)
{
    extern const uint8_t __doom_wad_start[], __doom_wad_end[];
    return (struct game_image){
        __doom_wad_start,
        (uintptr_t)__doom_wad_end - (uintptr_t)__doom_wad_start, "doom1.wad"};
}

struct game_image session_image(void);

#ifdef TBT_LAUNCHER
#define CONSOLE_IWAD (session_image().name)
#else
#define CONSOLE_IWAD "doom1.wad"
#endif
