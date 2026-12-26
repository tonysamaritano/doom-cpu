#include <nuttx/clock.h>
#include <nuttx/irq.h>
#include <nuttx/sched.h>
#include <pthread.h>
#include <sched.h>
#include <semaphore.h>

#include "../../firmware/nuttx/boards/common/irq_timer.h"
#include "nuttx_test.h"
#include "sched/sched.h"

enum
{
    SWEEPS = 1024,
    DELAY = 4096
};
static sem_t ready;
static xcpt_t tick;
static struct tcb_s *worker;
static uintreg_t *volatile snapshot;
static volatile unsigned resumed, observed;
static volatile bool armed;
static struct
{
    uint32_t low[4];
    _Alignas(STACKFRAME_ALIGN) uint8_t stack[PTHREAD_STACK_MIN];
    uint32_t high[4];
} storage;

extern int hold_registers(void);
extern void rd32_switch(uintreg_t request);
// Assembly increments progress and samples wake immediately before switching.
volatile struct
{
    uint32_t progress;
    uint32_t wake;
} activity;
static volatile uint32_t stopped, stopped_pc;
static unsigned before, after;
extern uint32_t spin_start[], spin_end[];

// Keep the real periodic handler responsible for elapsed ticks and for
// rearming the periodic compare, even when the test deadline was earlier.
static int timer(int irq, void *context, void *arg)
{
    int result = tick(irq, context, arg);
    if (armed)
    {
        CHECK(result == 0 && up_interrupt_context() && !up_irq_save());
        CHECK(running_task() == worker && worker->xcp.regs == context);
        stopped = activity.progress;
        snapshot = context;
        stopped_pc = snapshot[REG_PC];
        armed = false;
        CHECK(sem_post(&ready) == 0);
        CHECK(this_task() != worker && running_task() == worker);
    }
    return result;
}

extern int __real_irq_attach(int irq, xcpt_t handler, void *arg);
int __wrap_irq_attach(int irq, xcpt_t handler, void *arg)
{
    if (irq == IRQ_TIMER_LINE && handler)
    {
        CHECK(!tick);
        tick = handler;
        handler = timer;
    }
    return __real_irq_attach(irq, handler, arg);
}

static void *spin(void *arg)
{
    worker = this_task();
    CHECK(worker->stack_alloc_ptr == storage.stack);
    // Sweep the programmed delay by one counter cycle per iteration.
    // Both simulators must take the interrupt inside the register loop.
    for (unsigned i = 0; i < SWEEPS; ++i)
    {
        CHECK(up_irq_save() == 1);
        activity.wake = 0;
        armed = true;
        const uint64_t due = timer_ticks() + DELAY + i;
        timer_write(IRQ_TIMER_COMPARE_LO, (uint32_t)due);
        timer_write(IRQ_TIMER_COMPARE_HI, (uint32_t)(due >> 32));
        up_irq_enable();
        CHECK(hold_registers() == 0);
        CHECK(!armed && observed == i + 1 && !worker->xcp.regs);
        ++resumed;
    }
    return NULL;
}

static void check_frame(void)
{
    // The waiter must run while the interrupted frame is still suspended.
    const uintreg_t *regs = snapshot;
    CHECK(regs && worker->xcp.regs == regs && regs[REG_IE] == 1);
    CHECK(regs[REG_SP] == (uintptr_t)(regs + XCPTCONTEXT_REGS));
    CHECK(activity.progress == stopped && regs[REG_PC] == stopped_pc);
    if (stopped_pc == (uintptr_t)rd32_switch)
        ++before;
    else if (stopped_pc == (uintptr_t)rd32_switch + sizeof(uint32_t))
        ++after;
    else
        CHECK(stopped_pc >= (uintptr_t)spin_start &&
              stopped_pc < (uintptr_t)spin_end);
    for (unsigned r = 4; r < 32; ++r)
        CHECK(regs[r] == 257 * r);
}

void test_preempt(void)
{
    pthread_attr_t attr;
    pthread_t id;
    struct sched_param lower = {.sched_priority = CONFIG_INIT_PRIORITY - 1};
    CHECK(sem_init(&ready, 0, 0) == 0);
    CHECK(pthread_attr_init(&attr) == 0);
    CHECK(pthread_attr_setstack(&attr, storage.stack, sizeof(storage.stack)) ==
          0);
    CHECK(pthread_attr_setinheritsched(&attr, PTHREAD_EXPLICIT_SCHED) == 0);
    CHECK(pthread_attr_setschedparam(&attr, &lower) == 0);
    for (unsigned i = 0; i < 4; ++i)
        storage.low[i] = storage.high[i] = 0xdeadbeef;
    uint64_t start = timer_ticks();
    clock_t ticks = clock_systime_ticks();
    CHECK(pthread_create(&id, &attr, spin, NULL) == 0);
    for (unsigned i = 0; i < SWEEPS; ++i)
    {
        CHECK(sem_wait(&ready) == 0 && !up_interrupt_context() && resumed == i);
        check_frame();
        snapshot = NULL;
        ++observed;
        activity.wake = 1;
    }
    CHECK(pthread_join(id, NULL) == 0 && resumed == SWEEPS);
    for (unsigned i = 0; i < 4; ++i)
        CHECK(storage.low[i] == 0xdeadbeef && storage.high[i] == 0xdeadbeef);
    CHECK(pthread_attr_destroy(&attr) == 0 && sem_destroy(&ready) == 0);
    // A missing rearm must also fail after the final one-shot interrupt.
    const uint64_t period =
        (uint64_t)IRQ_TIMER_HZ * USEC_PER_TICK / USEC_PER_SEC;
    uint64_t finish = timer_ticks() + 3 * period;
    while (timer_ticks() < finish)
    {
    }
    uint64_t elapsed = timer_ticks() - start;
    uint64_t reported = (clock_systime_ticks() - ticks) * period;
    CHECK(elapsed <= reported + period && reported <= elapsed + period);
    CHECK(before && after);
    up_puts("Preemption verified");
}
