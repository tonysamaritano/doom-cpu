#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// Read only the selected release, closing the file before returning. The
// caller must still verify these bytes before handing them to the engine.
typedef bool (*image_progress)(size_t done, size_t total);
int image_read(const char *path, uint8_t *buffer, size_t capacity, size_t size,
               image_progress progress);
