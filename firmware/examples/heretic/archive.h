/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once
#include "saves.h"

void raven_begin(void);
bool raven_store(int slot);
bool raven_load(const char *filename);
