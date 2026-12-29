// Dashboard only. Keep counter collection independent of the display.
#include "buttons.h"
#include "irq_timer.h"
#include "lcd.h"
#include "monitor.h"
#include <malloc.h>
#include <nuttx/clock.h>
#include <nuttx/irq.h>
#include <nuttx/net/netstats.h>
#include <nuttx/sched.h>

_Static_assert(PERF_SIZE == COUNTERS * sizeof(uint32_t), "counter layout");
static uint64_t start;
static uint32_t previous[COUNTERS];

static void snapshot(uint32_t values[COUNTERS])
{
    const volatile uint32_t *regs =
        (const volatile uint32_t *)(uintptr_t)PERF_BASE;
    // Word zero latches the entire bank. Serialize with the rdperf command.
    irqstate_t flags = enter_critical_section();
    for (unsigned i = 0; i < COUNTERS; ++i)
        values[i] = regs[i];
    leave_critical_section(flags);
}

void telemetry_start(void)
{
    start = timer_ticks();
    snapshot(previous);
}

static void count_task(struct tcb_s *task, void *arg)
{
    struct readings *r = arg;
    ++r->tasks;
    r->stack_bytes += task->adj_stack_size;
}

bool telemetry_update(struct readings *r)
{
    uint64_t now = timer_ticks();
    if (now - start < IRQ_TIMER_HZ / 4)
        return false;

    // A delayed reader cannot recover an entire lost counter revolution.
    // At most one event per clock. One second of margin covers sampling skew.
    if (now - start >= UINT32_MAX - IRQ_TIMER_HZ)
    {
        telemetry_start();
        return false;
    }
    uint32_t counters[COUNTERS];
    snapshot(counters);
    start = now;
    for (unsigned i = 0; i < COUNTERS; ++i)
    {
        r->delta[i] = counters[i] - previous[i];
        previous[i] = counters[i];
    }

    struct timespec uptime;
    clock_systime_timespec(&uptime);
    r->uptime = uptime.tv_sec;
    r->tasks = r->stack_bytes = 0;
    nxsched_foreach(count_task, r);
    struct cpuload_s idle;
    r->busy_tenths = UINT32_MAX;
    if (clock_cpuload(0, &idle) == 0 && idle.total && idle.active <= idle.total)
        r->busy_tenths = 1000 - (1000ULL * idle.active) / idle.total;

    struct mallinfo heap = mallinfo();
    r->arena = heap.arena;
    r->used = heap.uordblks;
    r->free_bytes = heap.fordblks;
    r->largest = heap.mxordblk;
    r->holes = heap.ordblks;
    r->allocations = heap.aordblks;

    // The streaming bridge counts indexed_scanout commits. Local TFT
    // presentations never advance this register, even while monitoring.
    r->net_frames = lcd[LCD_FRAMES];
    r->pins = *(volatile const uint32_t *)(uintptr_t)INPUTS_BASE;
    struct button_stats stats = rd32_buttons_stats();
    r->peak = stats.peak;
    r->resyncs = stats.resyncs;

    // Read counters only. No descriptors, socket calls or assumptions about
    // carrier.
    irqstate_t flags = enter_critical_section();
    struct net_stats_s net = g_netstats;
    leave_critical_section(flags);
    r->ipv4 = (struct traffic){net.ipv4.recv, net.ipv4.sent, net.ipv4.drop};
    r->tcp = (struct traffic){net.tcp.recv, net.tcp.sent, net.tcp.drop};
    r->udp = (struct traffic){net.udp.recv, net.udp.sent, net.udp.drop};
    r->retransmits = net.tcp.rexmit;
    return true;
}
