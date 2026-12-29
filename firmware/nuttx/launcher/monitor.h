#pragma once
#include "power.h"
#include <stdbool.h>
#include <stdint.h>

// Navigation never advances a held sample.
enum instrument
{
    CORE,
    KERNEL,
    IO,
    POWER,
    RAILS,
    SILICON,
    PROFILE,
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
    struct power power;
    struct run game;
    struct interval home, paused;
};

// Single dashboard reader. Restart the measurement window after any pause.
void telemetry_start(void);
bool telemetry_update(struct readings *out);
void telemetry_play(bool resume);
void telemetry_report(void);
void telemetry_frame(bool hangar);
void telemetry_wait(void);
void telemetry_wait_done(bool paused);

unsigned monitor_colors(void);
bool monitor_available(const struct readings *r, enum instrument page);
enum instrument monitor_step(const struct readings *r, enum instrument page,
                             bool forward);
uint16_t monitor_color(unsigned index);
void monitor_draw(uint8_t *frame, const struct readings *data,
                  enum instrument page, bool hold);
