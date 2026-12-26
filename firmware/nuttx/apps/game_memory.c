#include <stdint.h>
#include <string.h>

#include "game.h"

extern unsigned char __data_load[], __data_start[], __early_data_start[];
extern unsigned char __bss_start[], __early_bss_start[];

void doom_prepare_memory(void)
{
    // The two prefixes are outside the heap. UART and tick interrupts stay
    // enabled for the entire copy and clear, including on a dirty reboot.
    memcpy(__data_start, __data_load,
           (uintptr_t)__early_data_start - (uintptr_t)__data_start);

    // Match the word stores in start.S even with the byte-oriented libc.
    // The linker aligns both ends. BSS contains objects of many types.
    typedef uint32_t word_t __attribute__((__may_alias__));
    for (uintptr_t p = (uintptr_t)__bss_start; p < (uintptr_t)__early_bss_start;
         p += sizeof(word_t))
        *(word_t *)p = 0;
}
