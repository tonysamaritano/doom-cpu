/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once
#include "texel_pipeline_v1.h"

void raven_walls(void);
void raven_wall(int texture, int column, enum tp1_wall_tier tier);
int R_ColumnBytes(int texture, int column);
void raven_lights(void);
