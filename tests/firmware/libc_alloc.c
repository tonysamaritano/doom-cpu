#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

extern unsigned char _end[], __llvm_libc_heap_limit[];

static bool in_heap(const void *pointer, size_t bytes)
{
    uintptr_t address = (uintptr_t)pointer;
    uintptr_t start = (uintptr_t)_end;
    uintptr_t limit = (uintptr_t)__llvm_libc_heap_limit;
    return address >= start && address < limit && bytes <= limit - address &&
           address % _Alignof(max_align_t) == 0;
}

static bool check_heap(void)
{
    unsigned char *allocation = malloc(64);
    if (!in_heap(allocation, 64))
        return false;
    allocation[0] = 0x12;
    allocation[63] = 0x34;

    unsigned char *grown = realloc(allocation, 256);
    if (!in_heap(grown, 256) || grown[0] != 0x12 || grown[63] != 0x34)
        return false;

    size_t heap_bytes = (uintptr_t)__llvm_libc_heap_limit - (uintptr_t)_end;
    if (malloc(heap_bytes) != NULL)
        return false;
    free(grown);

    /* Leave room for metadata, but require the allocator to reclaim grown. */
    size_t large_bytes = heap_bytes - 64;
    allocation = malloc(large_bytes);
    if (!in_heap(allocation, large_bytes))
        return false;
    free(allocation);
    return true;
}

void main(void)
{
    puts(check_heap() ? "Allocator OK" : "Allocator failed");
}
