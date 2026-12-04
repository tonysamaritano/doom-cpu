#ifndef DOOM_RD32I_SHORTPTR_H
#define DOOM_RD32I_SHORTPTR_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C"
{
#endif
    extern unsigned char __doom_shortptr_base[];
    extern unsigned char __doom_shortptr_end[];
#ifdef __cplusplus
}
#endif

typedef uint16_t shortptr_t;

static inline void *shortptr_to_ptr(shortptr_t encoded)
{
    return encoded ? (void *)((uintptr_t)__doom_shortptr_base +
                              (uintptr_t)encoded * 4u)
                   : NULL;
}

static inline shortptr_t ptr_to_shortptr(void *pointer)
{
    if (!pointer)
    {
        return 0;
    }

    uintptr_t address = (uintptr_t)pointer;
    uintptr_t base = (uintptr_t)__doom_shortptr_base;
    uintptr_t offset = address - base;
    if (address <= base || address >= (uintptr_t)__doom_shortptr_end ||
        (offset & 3u) || offset / 4u > UINT16_MAX)
    {
        panic("Doom pointer is outside the short pointer arena: %p", pointer);
    }
    return (shortptr_t)(offset / 4u);
}

#endif
