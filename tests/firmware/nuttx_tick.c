#include <nuttx/clock.h>
#include <nuttx/irq.h>
#include <nuttx/sched.h>
#include <rd32_soc.h>

#include "nuttx_no_panic.h"
#include "nuttx_test.h"
#include "sched/sched.h"

static struct tcb_s idle;
static xcpt_t handler;
static void *argument;
static volatile unsigned entries, ticks;
static volatile uint32_t last;

static uint32_t now(void)
{
    return *(volatile uint32_t *)(IRQ_TIMER_BASE + IRQ_TIMER_COUNT_LO);
}

int irq_attach(int irq, xcpt_t isr, void *arg)
{
    CHECK(irq == IRQ_TIMER_LINE && isr && !handler);
    handler = isr;
    argument = arg;
    return 0;
}

void irq_dispatch(int irq, void *context)
{
    CHECK(irq == IRQ_TIMER_LINE && handler);
    ++entries;
    CHECK(handler(irq, context, argument) == 0);
}

void nxsched_process_timer(void)
{
    CHECK(up_interrupt_context() && up_irq_save() == 0);
    last = now();
    ++ticks;
}

void __wrap_nx_start(void)
{
    up_initial_state(&idle);
    g_running_tasks[0] = &idle;
    g_readytorun.head = (dq_entry_t *)&idle;
    up_irqinitialize();
    CHECK(up_irq_save() == 1);
    const uint32_t period =
        (uint64_t)IRQ_TIMER_HZ * CONFIG_USEC_PER_TICK / USEC_PER_SEC;
    uint32_t start = now();
    up_timer_initialize();
    CHECK(handler && up_irq_save() == 0);

    // Hold off two deadlines. The next tick must stay on the original
    // grid rather than arriving a full tick after the late handler.
    while (now() - start < 2 * period + period / 4)
    {
    }
    CHECK(!ticks && !entries);
    up_irq_enable();
    CHECK(ticks == 2 && entries == 1);
    while (ticks < 3)
    {
    }
    CHECK(up_irq_save() == 1);
    CHECK(ticks == 3 && entries == 2);
    CHECK(last - start >= 3 * period && last - start < 3 * period + period / 8);
    up_puts("OK\n");
    for (;;)
    {
    }
}
