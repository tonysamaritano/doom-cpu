#include <nuttx/sched.h>
#include <string.h>

void up_initial_state(struct tcb_s *tcb)
{
    tcb->xcp = (struct xcptcontext){0};
    if (tcb->pid == IDLE_PROCESS_ID)
    {
        // nx_start is already using the top of this stack.
        extern unsigned char __idle_base[];
        tcb->stack_alloc_ptr = __idle_base;
        tcb->stack_base_ptr = __idle_base;
        tcb->adj_stack_size = CONFIG_IDLETHREAD_STACKSIZE;
        return;
    }

    // A restart keeps the arguments and TLS below stack_base_ptr.
    uintptr_t top = (uintptr_t)tcb->stack_base_ptr + tcb->adj_stack_size;
    uintreg_t *frame = (uintreg_t *)(top - XCPTCONTEXT_SIZE);
    memset(frame, 0, XCPTCONTEXT_SIZE);
    frame[REG_SP] = top;
    frame[REG_PC] = (uintptr_t)tcb->start;
    frame[REG_IE] = 1;
    tcb->xcp.regs = frame;
}

uintptr_t up_getusrpc(const void *context)
{
    // The profiler passes NULL while sampling the interrupted task.
    const uintreg_t *frame = context ? context : (const void *)running_regs();
    return frame[REG_PC];
}
