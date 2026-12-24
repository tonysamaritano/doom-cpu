/* SPDX-License-Identifier: GPL-2.0-or-later */
#ifndef DOOM_CPU_ARTY_TP1_H
#define DOOM_CPU_ARTY_TP1_H

#include "doom_tp1.h"
#include "r_defs.h"

byte *arty_colormaps(unsigned length);
uint32_t arty_wall_lights(const void *lights);
const byte *arty_wall_column(const byte *source, unsigned height);
const byte *demo1_wall_column(int texture, int column);
const byte *demo1_flat(int lump);
const byte *arty_sprite_column(const byte *source, unsigned count,
                               uint32_t position, uint32_t step);
const byte *arty_flat(const byte *source);
void arty_plane(const struct tp1_plane *plane, const visplane_t *visplane);

#endif
