#pragma once
#include "edition.h"

#define SD_ROOT "/mnt/sd"
#define SD_LIBRARY SD_ROOT "/DOOMOS"
#define SD_SAVES SD_LIBRARY "/SAVES"
enum
{
    SLOTS_PER_GAME = 4,
    SD_SLOTS = EDITIONS * SLOTS_PER_GAME
};
extern const char *const sd_games[SD_SLOTS];

struct volume
{
    unsigned capacity_mb, cluster_size;
    uint64_t free_bytes;
    unsigned candidates, occupied;
    bool folder;
};

void volume_home(void);
int volume_mount(struct volume *info, bool writable);
int volume_close(void);
int volume_saves(bool writable);
int volume_save(const char *path, bool replace, const uint8_t *bytes,
                size_t size);
int volume_space(const struct volume *info, size_t size, enum edition id);
int volume_store(const uint8_t *bytes, size_t size, enum edition id,
                 unsigned *slot, image_progress progress);
void volume_report(const struct volume *info);
