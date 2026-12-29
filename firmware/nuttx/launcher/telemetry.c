// The dashboard and the game never own the display concurrently.
#include "buttons.h"
#include "irq_timer.h"
#include "lcd.h"
#include "monitor.h"
#include <malloc.h>
#include <nuttx/clock.h>
#include <nuttx/irq.h>
#include <nuttx/net/netstats.h>
#include <nuttx/sched.h>
#include <stdio.h>

_Static_assert(PERF_SIZE == COUNTERS * sizeof(uint32_t), "counter layout");
static uint64_t start;
static uint32_t previous[COUNTERS];
static struct run game;
static bool pending;
static struct interval home, paused;
static struct boundary idle;

static struct boundary energy(void)
{
    struct boundary b = {.tick = timer_ticks()};
    board_energy(&b);
    return b;
}

// Record the last completed wait in each mode. The two callers share
// the dashboard and never nest. An interrupted wait publishes nothing.
void telemetry_wait(void)
{
    idle = energy();
}

void telemetry_wait_done(bool pause)
{
    struct interval span = {0};
    integrate(&span, idle, energy());
    irqstate_t flags = enter_critical_section();
    if (pause)
        paused = span;
    else
        home = span;
    leave_critical_section(flags);
}

static struct boundary boundary(void)
{
    // Use the same latch as rdperf.
    const volatile uint32_t *regs =
        (const volatile uint32_t *)(uintptr_t)PERF_BASE;
    struct boundary b = energy();
    (void)regs[CYCLES];
    b.retired = regs[RETIRED];
    return b;
}

void telemetry_play(bool resume)
{
    irqstate_t flags = enter_critical_section();
    if (resume)
        run_resume(&game, boundary());
    else
    {
        paused = (struct interval){0};
        run_begin(&game, boundary());
        pending = true;
    }
    leave_critical_section(flags);
}

void telemetry_frame(bool hangar)
{
    // A shell kill must not leave half a frame in the next report.
    irqstate_t flags = enter_critical_section();
    run_frame(&game, boundary(), hangar);
    leave_critical_section(flags);
}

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
    r->game = game;
    r->home = home;
    r->paused = paused;
    struct sensors s = {0};
    board_sensors(&s);
    power_observe(&r->power, &s);
    return true;
}

// Publish only after the game task has exited. UART transmission never
// enters a measured interval. Split wide totals for the small printf.
void telemetry_report(void)
{
    if (!pending)
        return;
    pending = false;
    const struct interval *p = &game.play;
    if (!game.frames || !p->metered)
        return;
    printf("TBT POWER frames=%u samples=%08x%08x ticks=%08x%08x "
           "board_uj=%08x%08x core_uj=%08x%08x\n",
           game.frames, (unsigned)(p->samples >> 32), (unsigned)p->samples,
           (unsigned)(p->ticks >> 32), (unsigned)p->ticks,
           (unsigned)(p->microjoules >> 32), (unsigned)p->microjoules,
           (unsigned)(p->core_uj >> 32), (unsigned)p->core_uj);
}
