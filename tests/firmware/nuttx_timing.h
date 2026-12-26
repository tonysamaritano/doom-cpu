#pragma once

#include <stdint.h>

// Retired markers give the observer boundaries without guest timing calls.
#define MARK(n) __asm__(".globl " #n "\n" #n ":\n addi r0,r0,0" ::: "memory")

enum
{
    LINE_BYTES = 64,
    LINES = 512
};

static inline void displace_data(void)
{
    static _Alignas(LINE_BYTES) volatile uint32_t
        displacement[LINES][LINE_BYTES / sizeof(uint32_t)];
    for (unsigned i = 0; i < LINES; ++i)
        (void)displacement[i][0];
}

extern void displace_instructions(void);
