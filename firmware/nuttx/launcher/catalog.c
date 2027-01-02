#include "catalog.h"
#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>

static uint32_t little_endian(const uint8_t *p)
{
    return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24;
}

// Read just the twelve-byte header. In particular, neither an IWAD tag
// nor a matching file size substitutes for edition_verify at launch.
static void identify(struct wad_entry *entry, const char *path)
{
    uint8_t header[12];
    entry->kind = BAD_WAD;
    entry->game = EDITIONS;
    if (entry->bytes < sizeof(header) ||
        image_prefix(path, header, sizeof(header)))
        return;
    uint32_t lumps = little_endian(header + 4);
    uint32_t offset = little_endian(header + 8);
    if (!lumps || offset < sizeof(header) || offset > entry->bytes ||
        lumps > (entry->bytes - offset) / 16)
        return;
    if (!memcmp(header, "PWAD", 4))
        entry->kind = ADD_ON;
    if (memcmp(header, "IWAD", 4))
        return;
    entry->kind = OTHER_IWAD;
    for (enum edition id = SHAREWARE; id < EDITIONS; ++id)
        if (entry->bytes == edition_info(id).size)
        {
            entry->kind = CATALOG_GAME;
            entry->game = id;
            break;
        }
}

const char *catalog_status(const struct wad_entry *entry)
{
    switch (entry->kind)
    {
    case CATALOG_GAME:
        return edition_info(entry->game).title;
    case OTHER_IWAD:
        return "ENGINE NEEDED";
    case ADD_ON:
        return "ADD-ON";
    default:
        return "INVALID";
    }
}

static bool before(const struct wad_entry *a, const struct wad_entry *b)
{
    if (a->kind != b->kind)
        return a->kind < b->kind;
    if (a->game != b->game)
        return a->game < b->game;
    return strcasecmp(a->name, b->name) < 0;
}

static bool wad_name(const char *name)
{
    size_t n = strlen(name);
    if (n <= 4 || name[0] == '.' || strcasecmp(name + n - 4, ".wad"))
        return false;
    for (size_t i = 0; i < n; ++i)
        if ((unsigned char)name[i] < 32 || name[i] == 127 || name[i] == '/' ||
            name[i] == '\\')
            return false;
    return true;
}

void catalog_scan(struct catalog *index, const char *directory)
{
    index->count = 0;
    index->mounted = directory != NULL;
    index->partial = false;
    if (!directory)
        return;
    DIR *dir = opendir(directory);
    if (!dir)
    {
        index->partial = errno != ENOENT;
        return;
    }

    // Bound both the RAM needed and the work on a cluttered card.
    for (unsigned seen = 0;; ++seen)
    {
        errno = 0;
        struct dirent *d = readdir(dir);
        if (!d)
        {
            if (errno)
                index->partial = true;
            break;
        }
        if (seen == 256)
        {
            index->partial = true;
            break;
        }
        if (!wad_name(d->d_name))
            continue;
        struct wad_entry next = {0};
        char path[WAD_NAME + 32];
        if (strlen(d->d_name) >= sizeof(next.name) ||
            snprintf(path, sizeof(path), "%s/%s", directory, d->d_name) >=
                (int)sizeof(path))
        {
            index->partial = true;
            continue;
        }
        struct stat st;
        if (stat(path, &st) < 0)
        {
            index->partial = true;
            continue;
        }
        if (!S_ISREG(st.st_mode))
            continue;
        if (index->count == MAX_WADS)
        {
            index->partial = true;
            break;
        }
        strcpy(next.name, d->d_name);
        next.bytes = st.st_size;
        identify(&next, path);
        unsigned at = index->count++;
        while (at && before(&next, &index->entries[at - 1]))
        {
            index->entries[at] = index->entries[at - 1];
            --at;
        }
        index->entries[at] = next;
    }
    closedir(dir);
}

const struct wad_entry *catalog_find(const struct catalog *index,
                                     const char *name)
{
    for (unsigned i = 0; i < index->count; ++i)
        if (!strcasecmp(name, index->entries[i].name))
            return &index->entries[i];
    return NULL;
}
