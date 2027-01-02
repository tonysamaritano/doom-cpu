/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_archive.h"
#include "doomstat.h"
#include "p_saveg.h"
#include "p_tick.h"
#include "saves.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// All globals here live in the deferred game image. The private heap
// reclaims the buffer even if the game exits in the middle of an action.
static byte *data;
static unsigned pos, limit;
static int slot;

uint8_t saveg_read8(void)
{
    if (pos < limit)
        return data[pos++];
    savegame_error = true;
    return 0;
}

void saveg_write8(uint8_t value)
{
    if (pos < limit)
        data[pos++] = value;
    else
        savegame_error = true;
}

unsigned archive_position(void)
{
    return pos;
}

static void release(void)
{
    free(data);
    data = NULL;
    pos = limit = 0;
}

bool archive_open(const char *name)
{
    // Doom's menu passes a logical filename, never a path to open.
    for (slot = 0; slot < SAVE_SLOTS; ++slot)
        if (!strcmp(name, P_SaveGameFile(slot)))
            break;
    data = malloc(SAVE_LIMIT);
    int size = data ? saves_read(slot, data) : 0;
    limit = size > 0 ? size : 0;
    pos = 0;
    savegame_error = false;
    if (!limit || !P_ReadSaveGameHeader() || savegame_error)
    {
        release();
        return false;
    }
    return true;
}

void archive_close(void)
{
    release();
    if (saves_recovered())
        players[consoleplayer].message = "SD SAVE RECOVERED";
    printf("SD loaded slot %d tic %d\n", slot + 1, leveltime);
}

bool archive_save(unsigned index, char *description)
{
    data = malloc(SAVE_LIMIT);
    if (!data)
        return false;
    pos = 0;
    limit = SAVE_LIMIT;
    savegame_error = false;
    P_WriteSaveGameHeader(description);
    P_ArchivePlayers();
    P_ArchiveWorld();
    P_ArchiveThinkers();
    P_ArchiveSpecials();
    P_WriteSaveGameEOF();
    bool ok = !savegame_error && saves_write(index, data, pos) == 0;
    if (ok)
        printf("SD saved slot %u tic %d bytes %u\n", index + 1, leveltime, pos);
    else
        puts("SD save failed");
    release();
    return ok;
}
