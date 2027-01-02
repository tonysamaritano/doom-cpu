/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once
#include "doomdef.h"

void raven_lights(void);
void raven_view(void);
const byte *raven_flat(int lump);
void raven_span(const byte *source);
