#pragma once

#include <stdbool.h>

void viewer_start(void);
bool viewer_connected(void);
// Only the foreground owner may install pending headers before PRESENT.
bool viewer_mirror(void);
