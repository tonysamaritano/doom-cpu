#ifndef DOOM_CPU_DOOM_TP1_H
#define DOOM_CPU_DOOM_TP1_H

#include "tables.h"
#include "texel_pipeline_v1.h"

struct tp1_wall_directory
{
    const uint32_t *columns;
    uint32_t geometry;
};

extern fixed_t tp1_finesine[5 * FINEANGLES / 4];
extern fixed_t tp1_finetangent[FINEANGLES / 2];

void tp_fence(void);
void tp1_fence_planes(void);
void tp1_init_tables(void);
void tp1_prepare_plane(void);
struct tp1_plane *tp1_acquire_plane(int lump, byte *source);

extern byte *ylookup[];
extern int columnofs[];

static inline uint32_t tp1_framebuffer(void)
{
    return (uintptr_t)(ylookup[0] + columnofs[0]);
}
void tp1_publish_plane(const struct tp1_plane *plane);

const struct tp1_wall_directory *R_ResolveWallDirectory(int texture);
int R_ReleaseWallDirectories(void);
enum
{
    TP1_PIN_WALL = 1 << 29,
    TP1_PIN_PLANE = 1 << 30,
};
void Z_TP1Pin(void *block, int pin);
void Z_TP1Unpin(void *block, int pin);

#endif
