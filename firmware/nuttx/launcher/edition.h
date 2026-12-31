#pragma once
#include "image_file.h"

enum edition
{
    SHAREWARE,
    ULTIMATE,
    DOOM_II,
    HERETIC,
    EDITIONS
};

struct release
{
    const char *name;
    const char *title;
    size_t size;
    const uint8_t *digest;
};

struct release edition_info(enum edition id);
int edition_verify(struct release game, const uint8_t *data, size_t size,
                   image_progress progress);
