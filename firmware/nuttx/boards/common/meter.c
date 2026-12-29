// Optional read-only board meter. Old consoles drive the high half of
// INPUTS low and fault on accesses to the meter window.
#include "meter_regs.h"
#include "rd32_devices.h"
#include "rd32_inputs.h"
#include "rd32_perf.h"
#include <errno.h>
#include <irq_timer.h>
#include <nuttx/irq.h>

_Static_assert(METER_HZ == 10000, "100 us integration period");

static const volatile uint32_t *const meter =
    (const volatile uint32_t *)(uintptr_t)METER_BASE;

// Accumulated products have 24 fractional bits. Split before scaling
// so long-running sessions never overflow the intermediate product.
static uint64_t energy(const volatile uint32_t *m, unsigned lo, unsigned hi,
                       unsigned scale)
{
    uint64_t raw = m[lo];
    raw |= (uint64_t)m[hi] << 32;
    return (raw >> 24) * scale + (((raw & 0xffffff) * scale + 0x800000) >> 24);
}

bool rd32_energy_locked(struct boundary *b)
{
    if ((rd32_input_levels() >> 16) != METER_SIGNATURE)
        return false;
    // Epoch latches both sums and all sensors. At 100 us per sample full
    // scale is 5.99 V * 4 A on the input and 3 V * 2 A on the core rail.
    const volatile uint32_t *m = meter;
    b->epoch = m[METER_EPOCH];
    b->samples = m[METER_COUNT];
    b->microjoules = energy(m, METER_BOARD_LO, METER_BOARD_HI, 2396);
    b->core_uj = energy(m, METER_CORE_LO, METER_CORE_HI, 600);
    return true;
}

static unsigned scale(unsigned raw, unsigned full)
{
    return ((raw & 4095) * full + 2048) >> 12;
}

int rd32_power_snapshot(struct rd32_power *sample)
{
    const volatile uint32_t *m = meter;
    irqstate_t flags = enter_critical_section();
    sample->totals.tick = timer_ticks();
    if (!rd32_energy_locked(&sample->totals))
    {
        leave_critical_section(flags);
        return -ENODEV;
    }
    sample->totals.retired = rd32_retired_locked();
    unsigned input = m[METER_INPUT], external = m[METER_EXTERNAL];
    unsigned core = m[METER_CORE], die = m[METER_DIE];
    leave_critical_section(flags);
    if (!sample->totals.epoch)
        return -EAGAIN;
    struct sensors *s = &sample->sensors;
    s->input_mv = scale(input, 5990);
    s->input_ma = scale(input >> 12, 4000);
    s->external_mv = scale(external, 16000);
    s->core_ma = scale(external >> 12, 2000);
    s->core_mv = scale(core, 3000);
    s->bram_mv = scale(core >> 12, 3000);
    s->aux_mv = scale(die, 3000);
    // Offset in the same fixed-point units before rounding once. C
    // integer division truncates toward zero on both sides of freezing.
    int temperature = (int)((die >> 12) & 4095) * 503975 - 273150 * 4096;
    int half = 50 * 4096;
    s->die_tenths =
        (temperature + (temperature < 0 ? -half : half)) / (100 * 4096);
    s->input = s->internal = s->core = true;
    // Leave the disconnected jack's small residual voltage blank.
    s->external = s->external_mv >= 1000;
    return 0;
}
