#pragma once
#include "rd32_devices.h"
#include <nuttx/irq.h>
#include <rd32_soc.h>

_Static_assert(PERF_SIZE == COUNTERS * sizeof(uint32_t),
               "Unexpected performance aperture");

static inline void rd32_perf_snapshot(uint32_t values[COUNTERS])
{
    const volatile uint32_t *regs =
        (const volatile uint32_t *)(uintptr_t)PERF_BASE;
    // Reading word zero latches all counters. Keep another reader from
    // replacing the snapshot until the last word has been collected.
    irqstate_t state = enter_critical_section();
    for (int i = 0; i < COUNTERS; ++i)
        values[i] = regs[i];
    leave_critical_section(state);
}

// The caller already holds the interrupt lock at the frame boundary.
// Read only the two words needed for a completed draw.
static inline uint32_t rd32_retired_locked(void)
{
    const volatile uint32_t *regs =
        (const volatile uint32_t *)(uintptr_t)PERF_BASE;
    (void)regs[CYCLES];
    return regs[RETIRED];
}
