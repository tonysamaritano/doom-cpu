#include <nuttx/clock.h>
#include <nuttx/irq.h>
#include <nuttx/sched.h>
#include <nuttx/wdog.h>
#include <sched.h>
#include <semaphore.h>

#include "../../firmware/nuttx/boards/common/irq_timer.h"
#include "nuttx_test.h"

static sem_t ready;
static volatile unsigned waiting, posted, resumed;

static void wake(wdparm_t round)
{
    CHECK(up_interrupt_context() && !up_irq_save());
    CHECK(waiting == round && posted + 1 == round);
    posted = round;
    CHECK(sem_post(&ready) == 0);
    CHECK(resumed < round && !up_irq_save());
}

static int waiter(int argc, char **argv)
{
    for (unsigned round = 1; round <= 2; ++round)
    {
        irqstate_t outer = enter_critical_section();
        irqstate_t inner = enter_critical_section();
        CHECK(outer == 1 && inner == 0);
        waiting = round;
        CHECK(sem_wait(&ready) == 0);
        CHECK(posted == round && !up_interrupt_context() && !up_irq_save());
        resumed = round;
        // The exiting task must not pass its interrupt mask to its successor.
        if (round == 2)
            return 0;
        leave_critical_section(inner);
        CHECK(!up_irq_save());
        leave_critical_section(outer);
    }
    return 1;
}

void test_critical(void)
{
    static struct wdog_s alarm;
    CHECK(sem_init(&ready, 0, 0) == 0);
    pid_t child =
        task_create("waiter", CONFIG_INIT_PRIORITY + 1, 2048, waiter, NULL);
    CHECK(child > 0 && waiting == 1);

    // Mask two deadlines. Only the outer restore may dispatch the watchdog.
    irqstate_t outer = enter_critical_section();
    irqstate_t inner = enter_critical_section();
    CHECK(outer == 1 && inner == 0);
    clock_t start = clock_systime_ticks();
    CHECK(wd_start(&alarm, 1, wake, 1) == 0);
    while (!(timer_word(IRQ_TIMER_PENDING) & IRQ_TIMER))
    {
    }
    const uint32_t period =
        (uint64_t)IRQ_TIMER_HZ * USEC_PER_TICK / USEC_PER_SEC;
    uint64_t finish = timer_ticks() + period + period / 4;
    while (timer_ticks() < finish)
    {
    }
    leave_critical_section(inner);
    CHECK(!up_irq_save() && !posted && clock_systime_ticks() == start);
    leave_critical_section(outer);
    CHECK(resumed == 1 && waiting == 2 && clock_systime_ticks() == start + 2);

    // Scheduler locks postpone the handoff but leave timer delivery enabled.
    sched_lock();
    sched_lock();
    CHECK(wd_start(&alarm, 1, wake, 2) == 0);
    while (posted != 2)
    {
    }
    CHECK(resumed == 1);
    sched_unlock();
    CHECK(resumed == 1 && up_irq_save() == 1);
    up_irq_enable();
    sched_unlock();
    CHECK(resumed == 2 && up_irq_save() == 1);
    up_irq_enable();
    CHECK(!nxsched_get_tcb(child) && sem_destroy(&ready) == 0);
    up_puts("Critical sections verified");
}
