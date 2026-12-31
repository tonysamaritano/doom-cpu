#pragma once
#include "image_file.h"

// The supervisor owns the staging window and all callbacks. The commit
// callback returns 0 for a verified new file, 1 for a verified duplicate
// or a negative error. Neither success may leave a volume mounted.
struct upload
{
    uint8_t *bytes;
    size_t capacity;
    bool (*ready)(unsigned port);
    image_progress progress;
    int (*commit)(void);
    // Map an exact STOR label to an admitted length, or zero to refuse.
    int (*select)(const char *name);
};

int transfer_receive(const struct upload *job);
