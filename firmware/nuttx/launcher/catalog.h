#pragma once
#include "edition.h"

// A listing is a hint, never an authorization to run a file.
enum wad_kind
{
    CATALOG_GAME,
    OTHER_IWAD,
    ADD_ON,
    BAD_WAD
};

enum
{
    MAX_WADS = 32,
    WAD_NAME = 96
};

struct wad_entry
{
    char name[WAD_NAME];
    enum wad_kind kind;
    enum edition game;
    size_t bytes;
};

struct catalog
{
    unsigned count;
    bool mounted, partial;
    struct wad_entry entries[MAX_WADS];
};

void catalog_scan(struct catalog *index, const char *directory);
const char *catalog_status(const struct wad_entry *entry);
const struct wad_entry *catalog_find(const struct catalog *index,
                                     const char *name);
