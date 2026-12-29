#pragma once
#include <stdbool.h>
#include <stdint.h>

enum
{
    TRACE = 48
};

// Cumulative readings captured at a render boundary. A source must change
// epoch across a reset or lost sample. Zero means no energy meter.
struct boundary
{
    uint64_t tick, microjoules, core_uj;
    uint32_t retired, epoch, samples;
};

struct interval
{
    uint64_t ticks, microjoules, core_uj;
    uint64_t samples;
    bool metered;
};

void integrate(struct interval *total, struct boundary start,
               struct boundary end);

struct run
{
    struct boundary last;
    struct interval play, hangar;
    uint64_t retired;
    unsigned frames;
    bool counted;
    int16_t tenths_ms[TRACE];
};

void run_begin(struct run *r, struct boundary start);
void run_resume(struct run *r, struct boundary start);
void run_frame(struct run *r, struct boundary end, bool hangar);

// Temperature in tenths of a degree C, voltages in mV. Keep the two
// voltage domains distinct even on boards that share a regulator.
struct range
{
    int low, now, high;
};

struct sensors
{
    bool internal, input, core, external;
    int die_tenths;
    unsigned core_mv, bram_mv, aux_mv;
    unsigned input_mv, input_ma, core_ma, external_mv;
};

// Optional board providers. Energy reads run in a critical section at
// frame boundaries. They must only copy a hardware accumulator snapshot.
// The dashboard polls sensors independently, once per refresh.
void board_energy(struct boundary *b);
void board_sensors(struct sensors *sample);

struct power
{
    struct sensors sample;
    struct range die, vccint, vccbram, vccaux, supply, load;
    int16_t temperature[TRACE];
    int16_t milliwatts[TRACE];
    unsigned thermal_count, power_count;
};

void power_observe(struct power *p, const struct sensors *sample);
