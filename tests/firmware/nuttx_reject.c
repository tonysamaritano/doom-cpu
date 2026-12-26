#include <assert.h>
#include <nuttx/irq.h>
#include <nuttx/sched.h>
#include <string.h>

#include "nuttx_test.h"
#include "sched/sched.h"

extern void rd32_switch(uintreg_t request);
static struct tcb_s idle;
static struct tcb_s invalid;

void irq_dispatch(int irq, void *context)
{
    CHECK(false);
}

void __assert(const char *filename, int line, const char *msg)
{
    for (;;)
    {
    }
}

// Verify the original trap reaches the panic hook before changing tasks.
void _assert(const char *filename, int line, const char *msg, void *regs)
{
    CHECK(up_interrupt_context() && running_task() == &idle);
    CHECK(regs == idle.xcp.regs && regs != NULL);
    CHECK(up_getusrpc(regs) == (uintptr_t)rd32_switch);
    CHECK(strcmp(msg, "Invalid resume stack") == 0);
    up_puts("REJECTED\n");
    for (;;)
    {
    }
}

void __wrap_nx_start(void)
{
    up_initial_state(&idle);
    g_running_tasks[0] = &idle;
    g_readytorun.head = (dq_entry_t *)&invalid;
    up_irqinitialize();
    up_irq_save();
    up_switch_context(&invalid, &idle);
    CHECK(false);
}
