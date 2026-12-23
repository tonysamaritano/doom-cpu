/* Arty DDR stores are write-through. The graphics window also charges a
 * round trip per store. Issue a whole word whenever both ends are aligned.
 * Clang's inline builtins handle aliasing and cannot call back into libc. */
#include <stdint.h>
#include <string.h>

void *memcpy(void *restrict output, const void *restrict input, size_t size)
{
    uint8_t *dst = output;
    const uint8_t *src = input;
    if ((((uintptr_t)dst | (uintptr_t)src) & 3) == 0)
    {
        while (size >= 4)
        {
            __builtin_memcpy_inline(__builtin_assume_aligned(dst, 4),
                                    __builtin_assume_aligned(src, 4), 4);
            dst += 4;
            src += 4;
            size -= 4;
        }
    }
    while (size--)
        *dst++ = *src++;
    return output;
}

void *memset(void *output, int value, size_t size)
{
    uint8_t *dst = output;
    if (((uintptr_t)dst & 3) == 0)
    {
        while (size >= 4)
        {
            __builtin_memset_inline(__builtin_assume_aligned(dst, 4), value, 4);
            dst += 4;
            size -= 4;
        }
    }
    while (size--)
        *dst++ = (uint8_t)value;
    return output;
}
