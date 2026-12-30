#pragma once
#include "image_file.h"

#define SD_ROOT "/mnt/sd"
#define SD_LIBRARY SD_ROOT "/DOOMOS"
enum
{
    SD_SLOTS = 4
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
int volume_space(const struct volume *info, size_t size);
int volume_store(const uint8_t *bytes, size_t size, unsigned *slot,
                 image_progress progress);
void volume_report(const struct volume *info);
