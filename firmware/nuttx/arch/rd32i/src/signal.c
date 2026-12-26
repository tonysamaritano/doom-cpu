#include <assert.h>
#include <nuttx/irq.h>
#include <nuttx/sched.h>
#include <string.h>

#include "sched/sched.h"
#include "trap.h"

static void deliver(void)
{
    struct tcb_s *task = this_task();
    do
    {
#ifndef CONFIG_SUPPRESS_INTERRUPTS
        up_irq_enable();
#endif
        task->sigdeliver(task);
        up_irq_save();
        // An IRQ can queue another action between the last dequeue and
        // masking interrupts. Keep this trampoline until the queue is idle.
    } while (!sq_empty(&task->sigpendactionq) &&
             !(task->flags & TCB_FLAG_SIGNAL_ACTION));

    task->sigdeliver = NULL;
    task->xcp.regs = task->xcp.saved_regs;
    task->xcp.saved_regs = NULL;
    rd32_restore();
}

void up_schedule_sigaction(struct tcb_s *task)
{
    // The single-CPU scheduler delivers to a running thread directly.
    // Deferred delivery always has a saved frame, including during an IRQ.
    uintreg_t *saved = task->xcp.regs;
    ASSERT(task->sigdeliver && !task->xcp.saved_regs);
    ASSERT(rd32_task_frame(task, saved));
    ASSERT((uintptr_t)saved - (uintptr_t)task->stack_base_ptr >=
           XCPTCONTEXT_SIZE);

    // Start the callback below the original frame so that a context
    // switch inside a handler cannot overwrite the interrupted registers.
    uintreg_t *frame = saved - XCPTCONTEXT_REGS;
    memcpy(frame, saved, XCPTCONTEXT_SIZE);
    frame[REG_PC] = (uintptr_t)deliver;
    frame[REG_SP] = (uintptr_t)saved;
    frame[REG_IE] = 0;
    task->xcp.saved_regs = saved;
    task->xcp.regs = frame;
}
