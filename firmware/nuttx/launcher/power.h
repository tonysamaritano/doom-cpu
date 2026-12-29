#pragma once
#include "rd32_devices.h"
#include <stdbool.h>
#include <stdint.h>

enum
{
    TRACE = 48
};

struct interval
{
    uint64_t ticks, microjoules, core_uj;
    uint64_t samples;
    bool metered;
};

void integrate(struct interval *total, const struct boundary *start,
               const struct boundary *end);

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
void run_frame(struct run *r, const struct boundary *end, bool hangar);

// Temperature in tenths of a degree C, voltages in mV. Keep the two
// voltage domains distinct even on boards that share a regulator.
struct range
{
    int low, now, high;
};

struct power
{
    struct sensors sample;
    struct range die, vccint, vccbram, vccaux, supply, load;
    int16_t temperature[TRACE];
    int16_t milliwatts[TRACE];
    unsigned thermal_count, power_count;
};

void power_observe(struct power *p, const struct sensors *sample);
