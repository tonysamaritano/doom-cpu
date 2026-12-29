#pragma once
#include <stdbool.h>
#include <stdint.h>

#define RD32_PANEL "/dev/rdpanel0"
#define RD32_BUTTONS "/dev/rdbuttons0"
#define RD32_POWER "/dev/rdpower0"
#define RD32_PERF "/dev/rdperf0"

// Each read returns one complete record. Only the exclusive writer gets
// the flat-build pixel address. Other clients may observe without drawing.
struct rd32_panel
{
    uint8_t *pixels;
    uint32_t width, height, net_frames;
    bool idle, panel_only;
};

struct rd32_keys
{
    uint64_t changed;
    uint32_t pins, peak, resyncs;
    uint16_t held;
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

// Cumulative readings captured at a render boundary. A source must change
// epoch across a reset or lost sample. Zero means no energy meter.
struct boundary
{
    uint64_t tick, microjoules, core_uj;
    uint32_t retired, epoch, samples;
};

// Temperature in tenths of a degree C, voltage in mV, current in mA.
struct sensors
{
    bool internal, input, core, external;
    int die_tenths;
    unsigned core_mv, bram_mv, aux_mv;
    unsigned input_mv, input_ma, core_ma, external_mv;
};

struct rd32_power
{
    struct boundary totals;
    struct sensors sensors;
};

// Boot registers the drivers once. They live for the life of the OS.
int rd32_devices_register(void);
void rd32_devices_unregister(void);
void rd32_buttons_observe(struct rd32_keys *keys);

// Frame code holds the interrupt lock across the energy and CPU latches.
bool rd32_energy_locked(struct boundary *b);
int rd32_power_snapshot(struct rd32_power *sample);
