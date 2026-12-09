#include "doom_tp1.h"
#include "i_system.h"
#include "z_zone.h"

#include <stdarg.h>
#include <stddef.h>
#include <stdlib.h>

static _Alignas(max_align_t) byte arena[2080];
static void *resident;
static void *pinned;
static unsigned releases;
static unsigned fences;

byte *I_ZoneBase(int *size)
{
    *size = sizeof(arena);
    return arena;
}

void I_Error(char *format, ...)
{
    va_list args;
    va_start(args, format);
    vfprintf(stderr, format, args);
    va_end(args);
    fputc('\n', stderr);
    exit(EXIT_FAILURE);
}

void tp_fence(void)
{
    ++fences;
}

void tp1_fence_planes(void)
{
}

int R_ReleaseWallDirectories(void)
{
    if (!pinned)
        return 0;
    tp_fence();
    Z_TP1Unpin(pinned, TP1_PIN_WALL);
    pinned = NULL;
    ++releases;
    return 1;
}

int main(void)
{
    Z_Init();
    Z_Malloc(1024, PU_CACHE, &resident);
    pinned = resident;
    Z_TP1Pin(pinned, TP1_PIN_WALL);
    Z_ChangeTag(resident, PU_CACHE);
    // The tail is too small. An allocation can succeed after evicting the
    // resident block immediately before the rover and merging the extents.
    void *merged = Z_Malloc(1600, PU_STATIC, NULL);
    if (!merged || resident || releases != 1 || fences != 2)
        I_Error("Zone pressure did not evict the resident backing and retry");
    Z_CheckHeap();
    Z_Free(merged);

    Z_Malloc(128, PU_CACHE, &resident);
    pinned = resident;
    Z_TP1Pin(pinned, TP1_PIN_WALL);
    Z_Free(resident);
    if (resident || releases != 2 || fences != 3)
        I_Error("Explicit free did not invalidate and drain the wall backing");
    Z_CheckHeap();
    return 0;
}
