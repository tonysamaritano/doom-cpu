#include "power.h"
#include "irq_timer.h"

_Static_assert(IRQ_TIMER_HZ % 10000 == 0,
               "Frame timing requires whole 100 us intervals");

void run_resume(struct run *r, struct boundary start)
{
    // Rebase all three counters together. Exclude the pause overlay,
    // its saved-picture restore and the wait for buttons to be released.
    r->last = start;
}

void run_begin(struct run *r, struct boundary start)
{
    *r = (struct run){.counted = true};
    run_resume(r, start);
}

void integrate(struct interval *total, const struct boundary *start,
               const struct boundary *end)
{
    bool valid = end->epoch && start->epoch == end->epoch &&
                 end->microjoules >= start->microjoules &&
                 end->core_uj >= start->core_uj;
    total->metered = valid && (!total->ticks || total->metered);
    total->ticks += end->tick - start->tick;
    if (total->metered)
    {
        total->microjoules += end->microjoules - start->microjoules;
        total->core_uj += end->core_uj - start->core_uj;
        total->samples += end->samples - start->samples;
    }
}

void run_frame(struct run *r, const struct boundary *end, bool hangar)
{
    const struct boundary *prev = &r->last;
    uint64_t ticks = end->tick - prev->tick;
    if (ticks > UINT32_MAX)
        r->counted = false;
    integrate(&r->play, prev, end);
    if (hangar)
        integrate(&r->hangar, prev, end);
    r->retired += end->retired - prev->retired;
    const unsigned per_tenth = IRQ_TIMER_HZ / 10000;
    r->tenths_ms[r->frames % TRACE] =
        ticks >= (uint64_t)INT16_MAX * per_tenth
            ? INT16_MAX
            : ((uint32_t)ticks + per_tenth / 2) / per_tenth;
    ++r->frames;
    r->last = *end;
}

static void update(struct range *r, int value, bool first)
{
    r->now = value;
    if (first || value < r->low)
        r->low = value;
    if (first || value > r->high)
        r->high = value;
}

void power_observe(struct power *p, const struct sensors *s)
{
    // Histories are contiguous. Never connect the two sides of a gap.
    p->sample = *s;
    if (s->internal)
    {
        bool first = !p->thermal_count;
        update(&p->die, s->die_tenths, first);
        update(&p->vccint, s->core_mv, first);
        update(&p->vccbram, s->bram_mv, first);
        update(&p->vccaux, s->aux_mv, first);
        p->temperature[p->thermal_count++ % TRACE] = s->die_tenths;
    }
    else
        p->thermal_count = 0;
    if (s->input)
    {
        unsigned mw = (s->input_mv * s->input_ma + 500) / 1000;
        bool first = !p->power_count;
        update(&p->supply, s->input_mv, first);
        update(&p->load, mw, first);
        p->milliwatts[p->power_count++ % TRACE] = mw;
    }
    else
        p->power_count = 0;
}
