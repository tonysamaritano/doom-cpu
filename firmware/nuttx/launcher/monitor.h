#pragma once
#include <stdbool.h>
#include <stdint.h>

// A single sample is shared by all three pages, including while held.
enum instrument
{
    CORE,
    KERNEL,
    IO,
    INSTRUMENTS
};

enum counter
{
    CYCLES,
    RETIRED,
    I_REQUESTS,
    I_MISSES,
    I_WAIT,
    D_REQUESTS,
    D_MISSES,
    D_WAIT,
    COUNTERS
};

struct traffic
{
    unsigned rx, tx, dropped;
};

struct readings
{
    uint32_t delta[COUNTERS];
    unsigned uptime, tasks, stack_bytes, busy_tenths;
    unsigned arena, used, free_bytes, largest, allocations, holes;
    unsigned net_frames, pins, peak, resyncs;
    struct traffic ipv4, tcp, udp;
    unsigned retransmits;
};

// Single dashboard reader. Restart the measurement window after any pause.
void telemetry_start(void);
bool telemetry_update(struct readings *out);

unsigned monitor_colors(void);
uint16_t monitor_color(unsigned index);
void monitor_draw(uint8_t *frame, const struct readings *data,
                  enum instrument page, bool hold);
