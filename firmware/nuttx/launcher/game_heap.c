/* Doom owns the entire zone plus a small set of ordinary libc allocations.
 * Only deferred objects are compiled with these five allocator names.
 * The supervisor destroys the heap after task teardown, even on error. */
#include "supervisor.h"
#include <nuttx/mm/mm.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static struct mm_heap_s *heap;
static void *arena;
enum
{
    ARENA_SIZE = (6 * 1024 + 512) * 1024
};

bool game_heap_open(void)
{
    // Reserve once. A long-lived network allocation between sessions
    // must not fragment the only block large enough for another zone.
    if (!arena)
#ifdef TBT_STORAGE
        // The card mount and shell allocate before the game. Keep their
        // allocation sizes from shifting the zone within a 4 KiB page.
        arena = memalign(4096, ARENA_SIZE);
#else
        arena = malloc(ARENA_SIZE);
#endif
    if (!arena)
        return false;
    heap = mm_initialize("game", arena, ARENA_SIZE);
    return heap != NULL;
}

void game_heap_close(void)
{
    mm_uninitialize(heap);
    heap = NULL;
}

void *game_malloc(size_t bytes)
{
    return mm_malloc(heap, bytes);
}

void *game_calloc(size_t n, size_t size)
{
    return mm_calloc(heap, n, size);
}

static void check_pointer(void *p)
{
    if (p && !mm_heapmember(heap, p))
    {
        puts("Invalid game heap pointer");
        exit(EXIT_FAILURE);
    }
}

void *game_realloc(void *p, size_t size)
{
    check_pointer(p);
    return mm_realloc(heap, p, size);
}

void game_free(void *p)
{
    check_pointer(p);
    mm_free(heap, p);
}

char *game_strdup(const char *s)
{
    size_t n = strlen(s) + 1;
    char *copy = game_malloc(n);
    if (copy)
        memcpy(copy, s, n);
    return copy;
}
