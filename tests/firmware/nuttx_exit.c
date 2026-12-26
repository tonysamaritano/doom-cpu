#include <assert.h>
#include <nuttx/irq.h>
#include <nuttx/sched.h>
#include <string.h>

#include "nuttx_test.h"
#include "sched/sched.h"

static struct tcb_s idle, worker, retiring;
static _Alignas(STACKFRAME_ALIGN) unsigned char worker_stack[2048];
static _Alignas(STACKFRAME_ALIGN) unsigned char retiring_stack[2048];
static uintreg_t idle_frame[XCPTCONTEXT_REGS], worker_frame[XCPTCONTEXT_REGS];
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

void irq_dispatch(int irq, void *context)
{
    CHECK(false);
}

int __wrap_nxtask_exit(void)
{
    uintptr_t sp = up_getsp();
    uintptr_t base = up_get_intstackbase(0);
    CHECK(sp > base && sp <= base + CONFIG_ARCH_INTERRUPTSTACK);
    CHECK(!up_interrupt_context() && up_irq_save() == 0);
    CHECK(phase == 2 && running_task() == &retiring);
    CHECK(idle.xcp.regs && worker.xcp.regs);
    memcpy(idle_frame, idle.xcp.regs, sizeof(idle_frame));
    memcpy(worker_frame, worker.xcp.regs, sizeof(worker_frame));
    g_readytorun.head = (dq_entry_t *)&worker;
    memset(&retiring, 0xa5, sizeof(retiring));
    memset(retiring_stack, 0xa5, sizeof(retiring_stack));
    phase = 3;
    return 0;
}

void __real_nxsched_switch_context(struct tcb_s *from, struct tcb_s *to);

void __wrap_nxsched_switch_context(struct tcb_s *from, struct tcb_s *to)
{
    if (phase == 3)
    {
        CHECK(up_interrupt_context() && up_irq_save() == 0);
        CHECK(from == &worker && to == &worker && running_task() == &worker);
        CHECK(!memcmp(idle_frame, idle.xcp.regs, sizeof(idle_frame)));
        CHECK(!memcmp(worker_frame, worker.xcp.regs, sizeof(worker_frame)));
        phase = 4;
    }
    __real_nxsched_switch_context(from, to);
}

static void retire(void)
{
    CHECK(phase == 1 && running_task() == &retiring);
    phase = 2;
    up_exit(0);
}

static void run_worker(void)
{
    CHECK(up_irq_save() == 1);
    phase = 1;
    g_readytorun.head = (dq_entry_t *)&retiring;
    up_switch_context(&retiring, &worker);
    CHECK(phase == 4 && !up_interrupt_context() && up_irq_save() == 0);
    CHECK(running_task() == &worker && !worker.xcp.regs);
    phase = 5;
    g_readytorun.head = (dq_entry_t *)&idle;
    up_switch_context(&idle, &worker);
    CHECK(false);
}

static void prepare(struct tcb_s *task, int pid, void (*entry)(void),
                    void *stack, size_t size)
{
    task->pid = pid;
    task->start = entry;
    task->stack_alloc_ptr = stack;
    task->stack_base_ptr = stack;
    task->adj_stack_size = size;
    up_initial_state(task);
}

void __wrap_nx_start(void)
{
    up_initial_state(&idle);
    prepare(&worker, 1, run_worker, worker_stack, sizeof(worker_stack));
    prepare(&retiring, 2, retire, retiring_stack, sizeof(retiring_stack));
    g_running_tasks[0] = &idle;
    g_readytorun.head = (dq_entry_t *)&idle;
    up_irqinitialize();
    CHECK(up_irq_save() == 1);
    g_readytorun.head = (dq_entry_t *)&worker;
    up_switch_context(&worker, &idle);
    CHECK(phase == 5 && !up_interrupt_context() && up_irq_save() == 0);
    CHECK(running_task() == &idle && !idle.xcp.regs);
    for (unsigned i = 0; i < sizeof(retiring); ++i)
        CHECK(((unsigned char *)&retiring)[i] == 0xa5);
    for (unsigned i = 0; i < sizeof(retiring_stack); ++i)
        CHECK(retiring_stack[i] == 0xa5);
    up_puts("OK\n");
    for (;;)
    {
    }
}
