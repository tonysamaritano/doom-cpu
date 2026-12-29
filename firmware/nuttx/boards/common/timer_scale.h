#pragma once

#include <stdint.h>

// Split long intervals before scaling so even a full counter fits.
static inline uint64_t rd32_timer_us(uint64_t ticks, uint32_t hz)
{
    if (hz % 1000000 == 0)
        return ticks / (hz / 1000000);
    return ticks / hz * 1000000 + ticks % hz * 1000000 / hz;
}

// The unsigned difference also covers a rollover of the timer low word.
// Track whole input cycles when possible, otherwise retain the fraction
// of an output tick in units of 1/hz across scheduler boundaries.
static inline uint32_t rd32_load_delta(uint32_t now, uint32_t *base,
                                       uint32_t *fraction, uint32_t hz,
                                       uint32_t rate)
{
    uint32_t elapsed = now - *base;
    if (hz % rate == 0)
    {
        uint32_t step = hz / rate;
        uint32_t ticks = elapsed / step;
        *base += ticks * step;
        return ticks;
    }
    uint64_t scaled = (uint64_t)elapsed * rate + *fraction;
    *base = now;
    *fraction = scaled % hz;
    return scaled / hz;
}
