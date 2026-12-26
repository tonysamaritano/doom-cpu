#include <nuttx/irq.h>
#include <nuttx/sched.h>
#include <string.h>

#include "nuttx_no_panic.h"
#include "nuttx_test.h"

static struct tcb_s task;
static _Alignas(STACKFRAME_ALIGN) uintreg_t stack[2 * XCPTCONTEXT_REGS];
static uintreg_t before[2 * XCPTCONTEXT_REGS];
static bool expecting;

void irq_dispatch(int irq, void *context)
{
    CHECK(false);
}

static void deliver(struct tcb_s *recipient)
{
    CHECK(false);
}

void __wrap___assert(const char *filename, int line, const char *msg)
{
    CHECK(expecting && filename && strstr(filename, "/signal.c"));
    CHECK(task.xcp.regs == stack + XCPTCONTEXT_REGS && !task.xcp.saved_regs);
    CHECK(!memcmp(stack, before, sizeof(stack)));
    up_puts("OK\n");
    for (;;)
    {
    }
}

void __wrap_nx_start(void)
{
    uintreg_t *saved = stack + XCPTCONTEXT_REGS;
    saved[REG_SP] = (uintptr_t)(saved + XCPTCONTEXT_REGS);
    task.sigdeliver = deliver;
    task.xcp.regs = saved;
    task.stack_base_ptr = stack;
    task.adj_stack_size = sizeof(stack);

    // Exactly one free frame is enough.
    up_schedule_sigaction(&task);
    CHECK(task.xcp.regs == stack && task.xcp.saved_regs == saved);

    // Raise only the lower bound. The saved frame and its SP remain valid.
    task.stack_base_ptr = (unsigned char *)stack + STACKFRAME_ALIGN;
    task.adj_stack_size -= STACKFRAME_ALIGN;
    task.xcp.regs = saved;
    task.xcp.saved_regs = NULL;
    memset(stack, 0xa5, XCPTCONTEXT_SIZE);
    memcpy(before, stack, sizeof(stack));
    expecting = true;
    up_schedule_sigaction(&task);
    CHECK(false);
}
