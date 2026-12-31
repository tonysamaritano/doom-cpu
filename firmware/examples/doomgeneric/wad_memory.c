/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_image.h"
#include "w_file.h"

#include <limits.h>
#include <string.h>

extern const unsigned char *doomgeneric_benchmark_wad;
extern size_t doomgeneric_benchmark_wad_size;

static wad_file_t *open_wad(char *path);

int doomgeneric_wad_available(const char *path)
{
    const char *name = strrchr(path, '/');
    name = name ? name + 1 : path;
    return strcmp(name, CONSOLE_IWAD) == 0 && doomgeneric_benchmark_wad &&
           doomgeneric_benchmark_wad_size >= 12 &&
           doomgeneric_benchmark_wad_size <= UINT_MAX &&
           memcmp(doomgeneric_benchmark_wad, "IWAD", 4) == 0;
}

static void close_wad(wad_file_t *file)
{
    (void)file;
}

static size_t read_wad(wad_file_t *file, unsigned int offset, void *buffer,
                       size_t bytes)
{
    if (offset >= file->length)
        return 0;
    if (bytes > file->length - offset)
        bytes = file->length - offset;
    memcpy(buffer, doomgeneric_benchmark_wad + offset, bytes);
    return bytes;
}

/* The engine's ordinary lump cache provides alignment even for odd offsets
 * within the WAD. Copy each lump from ROM into its normal zone allocation. */
wad_file_class_t stdc_wad_file = {open_wad, close_wad, read_wad};

static wad_file_t *open_wad(char *path)
{
    static wad_file_t file = {.file_class = &stdc_wad_file};
    if (!doomgeneric_wad_available(path))
        return NULL;

    file.length = (unsigned int)doomgeneric_benchmark_wad_size;
    return &file;
}
