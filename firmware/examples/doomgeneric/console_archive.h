/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once
#include <stdbool.h>
#include <stdint.h>

// Keep Doom's byte order, alignment and serializer. Only the backing
// store changes in the storage build.
uint8_t saveg_read8(void);
void saveg_write8(uint8_t value);
unsigned archive_position(void);
bool archive_open(const char *name);
void archive_close(void);
bool archive_save(unsigned slot, char *description);
