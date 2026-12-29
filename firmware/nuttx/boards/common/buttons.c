#include <nuttx/arch.h>
#include <nuttx/board.h>
#include <nuttx/clock.h>
#include <nuttx/irq.h>

#include "buttons.h"
#include "irq_timer.h"
#include "rd32_devices.h"

static struct button_stream stream;
static volatile bool sampling_stopped;
_Static_assert(INPUTS_BITS <= 16, "button mask does not fit");

void board_timerhook(void)
{
    if (sampling_stopped)
        return;

    /* Several delayed ticks can arrive together. Measure real elapsed
     * counter time, rounding the minimum separation up to a whole count. */
    const uint64_t units = (uint64_t)IRQ_TIMER_HZ * CONFIG_USEC_PER_TICK;
    const uint64_t gap = (units + 2 * USEC_PER_SEC - 1) / (2 * USEC_PER_SEC);
    uint32_t pins = *(volatile const uint32_t *)(uintptr_t)INPUTS_BASE;
    uint64_t now = timer_ticks();
    button_stream_sample(&stream, (uint16_t)pins, now, gap);
}

void rd32_buttons_stop(void)
{
    /* One byte store on the same core as the tick interrupt. */
    sampling_stopped = true;
}

struct button_sample rd32_buttons_flush(void)
{
    irqstate_t flags = up_irq_save();
    uint16_t held = button_stream_flush(&stream);
    uint64_t now = timer_ticks();
    up_irq_restore(flags);
    return (struct button_sample){now, held};
}

enum button_result rd32_buttons_take(struct button_sample *sample)
{
    irqstate_t flags = up_irq_save();
    enum button_result result = button_stream_take(&stream, sample);
    up_irq_restore(flags);
    return result;
}

struct button_stats rd32_buttons_stats(void)
{
    irqstate_t flags = up_irq_save();
    struct button_stats stats = {stream.peak, stream.resyncs};
    up_irq_restore(flags);
    return stats;
}

// Observers never flush, consume a pending transition or clear overflow.
void rd32_buttons_observe(struct rd32_keys *keys)
{
    irqstate_t flags = up_irq_save();
    keys->pins = *(volatile const uint32_t *)(uintptr_t)INPUTS_BASE;
    keys->changed = stream.current.at;
    keys->held = stream.current.held;
    keys->peak = stream.peak;
    keys->resyncs = stream.resyncs;
    up_irq_restore(flags);
}
