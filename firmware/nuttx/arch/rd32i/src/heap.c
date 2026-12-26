#include <nuttx/arch.h>

// The executable window and writable memory need not be contiguous.
extern unsigned char __heap_start[];
extern unsigned char __heap_end[];

void up_allocate_heap(void **heap_start, size_t *heap_size)
{
    *heap_start = __heap_start;
    *heap_size = (uintptr_t)__heap_end - (uintptr_t)__heap_start;
}
