/* SPDX-License-Identifier: GPL-2.0-or-later */
#ifndef DOOM_CPU_E1M1_TP1_H
#define DOOM_CPU_E1M1_TP1_H

#include "doom_tp1.h"

byte *e1m1_colormaps(unsigned length);
uint32_t e1m1_wall_lights(const void *lights);
const byte *e1m1_wall_column(const byte *source, unsigned height);
const byte *demo1_wall_column(int texture, int column);
const byte *demo1_flat(int lump);
const byte *e1m1_sprite_column(const byte *source, unsigned count,
                               uint32_t position, uint32_t step);
const byte *e1m1_flat(const byte *source);
void e1m1_plane(const struct tp1_plane *plane);

#endif
