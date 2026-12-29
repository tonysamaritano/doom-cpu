#pragma once
#include "soc.h"
#include <stdint.h>

// A raw level is used only to suppress held keys during handoff and to
// identify the optional meter. Queued input remains debounced.
static inline uint32_t rd32_input_levels(void)
{
    return *(volatile const uint32_t *)(uintptr_t)INPUTS_BASE;
}
