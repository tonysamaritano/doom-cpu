#pragma once
#include "image_file.h"

// The supervisor owns the staging window and all callbacks. The commit
// callback returns 0 for a verified new file, 1 for a verified duplicate
// or a negative error. Neither success may leave a volume mounted.
struct upload
{
    uint8_t *bytes;
    size_t size;
    bool (*ready)(unsigned port);
    image_progress progress;
    int (*commit)(void);
};

int transfer_receive(const struct upload *job);
