/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once
#include "graphics.h"
#include "r_local.h"
#include "texel_pipeline_v1.h"

enum
{
    COLUMNS = 512,
    HEIGHT = 128,
    FLATS = 16,
    FLAT_BYTES = 64 * 64
};

struct staging
{
    byte maps[NUMCOLORMAPS * 256];
    byte columns[COLUMNS][HEIGHT];
    uint32_t rows[LIGHTLEVELS][MAXLIGHTSCALE];
    byte flats[FLATS][FLAT_BYTES];
};

extern struct staging *const stage;
extern boolean queued;
