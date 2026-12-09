#include "doom_tp1.h"

#include "i_system.h"
#include "w_wad.h"
#include <string.h>

enum
{
    TP1_PLANE_SLOTS = 8,
};

fixed_t tp1_finesine[5 * FINEANGLES / 4];
fixed_t tp1_finetangent[FINEANGLES / 2];

static struct tp1_plane planes[TP1_PLANE_SLOTS];
static int flat_lumps[TP1_PLANE_SLOTS];
static unsigned plane_count;

void tp1_init_tables(void)
{
    memcpy(tp1_finesine, finesine, sizeof(tp1_finesine));
    memcpy(tp1_finetangent, finetangent, sizeof(tp1_finetangent));
}

void tp_fence(void)
{
    if (tp1_wait_idle() & TEXEL_PIPELINE_V1_STATUS_ERROR)
        I_Error("TP1: invalid renderer command");

    for (unsigned index = 0; index < plane_count; ++index)
    {
        Z_TP1Unpin((void *)(uintptr_t)planes[index].source, TP1_PIN_PLANE);
        W_ReleaseLumpNum(flat_lumps[index]);
    }
    plane_count = 0;
}

void tp1_fence_planes(void)
{
    if (plane_count)
        tp_fence();
}

void tp1_prepare_plane(void)
{
    if (plane_count == TP1_PLANE_SLOTS)
        tp_fence();
}

struct tp1_plane *tp1_acquire_plane(int lump, byte *source)
{
    Z_TP1Pin(source, TP1_PIN_PLANE);
    flat_lumps[plane_count] = lump;
    return &planes[plane_count++];
}

void tp1_publish_plane(const struct tp1_plane *plane)
{
    tp1_notify(TEXEL_PIPELINE_V1_REG_PLANE_GO, (uintptr_t)plane);
}
