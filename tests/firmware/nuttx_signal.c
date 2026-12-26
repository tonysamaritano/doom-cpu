#include <nuttx/irq.h>
#include <nuttx/sched.h>
#include <string.h>

#include "nuttx_no_panic.h"
#include "nuttx_test.h"
#include "sched/sched.h"

static struct tcb_s idle, worker;
static _Alignas(STACKFRAME_ALIGN) unsigned char stack[2048];
static uintreg_t snapshot[XCPTCONTEXT_REGS];
static sq_entry_t pending;
static volatile unsigned phase;

static void switch_to(struct tcb_s *next)
{
    struct tcb_s *current = this_task();
    g_readytorun.head = (dq_entry_t *)next;
    up_switch_context(next, current);
    CHECK(current == this_task() && running_task() == current);
    CHECK(!up_interrupt_context());
}

static void deliver(struct tcb_s *task)
{
    CHECK(task == this_task() && !up_interrupt_context());
    CHECK(task->sigdeliver == deliver && !task->xcp.regs);
    CHECK(up_irq_save() == 1);
    CHECK(task->xcp.saved_regs && up_getsp() < (uintptr_t)task->xcp.saved_regs);
    CHECK(!memcmp(snapshot, task->xcp.saved_regs, sizeof(snapshot)));
    if (task == &idle)
    {
        CHECK(phase == 5);
        phase = 6;
    }
    else if (phase == 0)
    {
        phase = 1;
        switch_to(&idle);
        CHECK(phase == 2 && up_irq_save() == 0);
        CHECK(!memcmp(snapshot, task->xcp.saved_regs, sizeof(snapshot)));
        // Simulate an action arriving after the queue was drained.
        sq_addlast(&pending, &task->sigpendactionq);
        phase = 3;
    }
    else
    {
        CHECK(phase == 3 && sq_remfirst(&task->sigpendactionq) == &pending);
        phase = 4;
    }
    up_irq_enable();
}

static void schedule(struct tcb_s *task)
{
    uintreg_t *original = task->xcp.regs;
    memcpy(snapshot, original, sizeof(snapshot));
    task->sigdeliver = deliver;
    up_schedule_sigaction(task);
    CHECK(task->xcp.saved_regs == original);
    CHECK(task->xcp.regs != original && !task->xcp.regs[REG_IE]);
    CHECK(up_getusrsp(task->xcp.regs) == (uintptr_t)original);
}

void irq_dispatch(int irq, void *context)
{
    CHECK(irq == IRQ_UART_TX_LINE && up_interrupt_context());
    CHECK(context == idle.xcp.regs && phase == 5);
    up_disable_irq(irq);
    schedule(&idle);
    CHECK(phase == 5);
}

static void run_worker(void)
{
    CHECK(phase == 4 && up_irq_save() == 0);
    CHECK(!worker.sigdeliver && !worker.xcp.saved_regs && !worker.xcp.regs);
    phase = 5;
    switch_to(&idle);
    CHECK(false);
}

void __wrap_nx_start(void)
{
    up_initial_state(&idle);
    worker.pid = 1;
    worker.start = run_worker;
    worker.stack_base_ptr = worker.stack_alloc_ptr = stack;
    worker.adj_stack_size = sizeof(stack);
    up_initial_state(&worker);
    worker.xcp.regs[REG_IE] = 0;
    g_running_tasks[0] = &idle;
    g_readytorun.head = (dq_entry_t *)&idle;
    up_irqinitialize();
    CHECK(up_irq_save() == 1);
    schedule(&worker);
    CHECK(phase == 0);
    switch_to(&worker);
    CHECK(phase == 1 && worker.sigdeliver == deliver && worker.xcp.regs);
    CHECK(worker.xcp.saved_regs && up_irq_save() == 0);
    phase = 2;
    switch_to(&worker);
    CHECK(phase == 5 && up_irq_save() == 0);
    up_enable_irq(IRQ_UART_TX_LINE);
    up_irq_enable();
    CHECK(phase == 6 && up_irq_save() == 1);
    CHECK(!idle.sigdeliver && !idle.xcp.saved_regs && !idle.xcp.regs);
    up_puts("OK\n");
    for (;;)
    {
    }
}
