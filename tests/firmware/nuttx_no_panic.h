#pragma once

#include <assert.h>
#include <nuttx/arch.h>

// These single-translation-unit fixtures run before the kernel can handle a
// panic.
void __assert(const char *filename, int line, const char *msg)
{
    up_puts("Unexpected assertion\n");
    for (;;)
    {
    }
}

void _assert(const char *filename, int line, const char *msg, void *regs)
{
    __assert(filename, line, msg);
}
