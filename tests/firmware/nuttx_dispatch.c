#include <assert.h>
#include <nuttx/irq.h>
#include <nuttx/sched.h>

#include "nuttx_test.h"
#include "sched/sched.h"

// Hold the ready list under test control, leaving frame construction,
// IRQ selection, context switching and the scheduler's SP check intact.
static struct tcb_s idle;
static struct tcb_s worker;
static _Alignas(STACKFRAME_ALIGN) unsigned char stack[2048];
static volatile unsigned phase;

void __assert(const char *filename, int line, const char *msg)
{
    up_puts("Unexpected assertion\n");
    for (;;)
    {
    }
}

void _assert(const char *filename, int line, const char *msg, void *regs)
{
    __assert(filename, line, msg);
}

static void check_running(struct tcb_s *task)
{
    CHECK(!up_interrupt_context());
    CHECK(g_running_tasks[0] == task && this_task() == task);
    CHECK(!task->xcp.regs);
}

void irq_dispatch(int irq, void *context)
{
    CHECK(irq == IRQ_UART_TX_LINE && phase == 0);
    CHECK(up_interrupt_context() && up_irq_save() == 0);
    CHECK(running_task() == &idle && idle.xcp.regs == context);
    CHECK(up_getusrpc(NULL) == idle.xcp.regs[REG_PC]);
    up_disable_irq(irq);
    g_readytorun.head = (dq_entry_t *)&worker;
    up_switch_context(&worker, &idle);
    // A switch requested by a handler takes effect only at trap return.
    CHECK(up_interrupt_context() && running_task() == &idle);
    CHECK(this_task() == &worker && worker.xcp.regs);
    phase = 1;
}

static void run_worker(void)
{
    check_running(&worker);
    CHECK(phase == 1 && up_irq_save() == 1);
    CHECK(idle.xcp.regs && idle.xcp.regs[REG_IE] == 1);
    phase = 2;
    g_readytorun.head = (dq_entry_t *)&idle;
    up_switch_context(&idle, &worker);
    check_running(&worker);
    CHECK(phase == 3 && up_irq_save() == 0);
    CHECK(idle.xcp.regs && idle.xcp.regs[REG_IE] == 0);
    phase = 4;
    g_readytorun.head = (dq_entry_t *)&idle;
    up_switch_context(&idle, &worker);
    CHECK(false);
}

void __wrap_nx_start(void)
{
    up_initial_state(&idle);
    worker.pid = 1;
    worker.start = run_worker;
    worker.stack_alloc_ptr = stack;
    worker.stack_base_ptr = stack;
    worker.adj_stack_size = sizeof(stack);
    up_initial_state(&worker);
    g_running_tasks[0] = &idle;
    g_readytorun.head = (dq_entry_t *)&idle;
    up_irqinitialize();

    // Exercise a stale IRQ without a live source, then a no-change switch.
    CHECK(up_irq_save() == 1);
    _Alignas(STACKFRAME_ALIGN) uintreg_t frame[XCPTCONTEXT_REGS] = {0};
    frame[REG_SP] = (uintptr_t)(frame + XCPTCONTEXT_REGS);
    frame[REG_PC] = 0x200;
    CHECK(rd32_dispatch(frame, 0x8000000b, 0) == frame);
    CHECK(frame[REG_PC] == 0x200 && phase == 0);
    check_running(&idle);
    up_switch_context(&idle, &idle);
    check_running(&idle);
    CHECK(up_irq_save() == 0);

    up_enable_irq(IRQ_UART_TX_LINE);
    up_irq_enable();
    check_running(&idle);
    CHECK(phase == 2 && up_irq_save() == 1);
    CHECK(worker.xcp.regs && worker.xcp.regs[REG_IE] == 0);
    phase = 3;
    g_readytorun.head = (dq_entry_t *)&worker;
    up_switch_context(&worker, &idle);
    check_running(&idle);
    CHECK(phase == 4 && up_irq_save() == 0);
    up_puts("OK\n");
    for (;;)
    {
    }
}
