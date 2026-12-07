#ifndef DOOMGENERIC_STDIO_H
#define DOOMGENERIC_STDIO_H

/* Bare-metal LLVM libc exports the standard formatters. Keep Clang's
 * format checking without selecting the hosted modular entry points. */
#define LLVM_LIBC_MACROS_LIBC_MODULAR_FORMAT_PRINTF_H
#define _LIBC_MODULAR_FORMAT_PRINTF(implementation, format_index, first_arg)   \
    __attribute__((__format__(__printf__, format_index, first_arg)))

#include_next <stdio.h>

#endif
