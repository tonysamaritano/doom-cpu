#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// Read only the selected release, closing the file before returning. The
// caller must still verify these bytes before handing them to the engine.
typedef bool (*image_progress)(size_t done, size_t total);
int image_read(const char *path, uint8_t *buffer, size_t capacity, size_t size,
               image_progress progress);
// Read a fixed-length prefix, allowing more bytes to follow.
int image_prefix(const char *path, uint8_t *buffer, size_t bytes);
// Compare through a bounded scratch buffer, keeping the upload intact.
int image_compare(const char *path, uint8_t *scratch, size_t capacity,
                  const uint8_t *expected, size_t size,
                  image_progress progress);
