#include <assert.h>
#include <nuttx/arch.h>
#include <nuttx/irq.h>
#include <nuttx/sched.h>

#include "sched/sched.h"
#include "task/task.h"
#include "trap.h"

#define EXTERNAL_INTERRUPT 0x8000000b
#define ILLEGAL_INSTRUCTION 2

// Exit also runs on the interrupt stack, outside an interrupt.
static volatile bool in_handler;

bool up_interrupt_context(void)
{
    return in_handler;
}

void up_switch_context(struct tcb_s *to, struct tcb_s *from)
{
    // IRQ handlers can wake another task. Trap return already selects it.
    if (!up_interrupt_context())
        rd32_switch(RD32_SWITCH);
}

#ifdef CONFIG_SCHED_CPULOAD_EXTCLK
// NuttX 13.1.1 exports the per-task routine but its private prototype
// is guarded by SYSCLK or CRITMONITOR. The public tick routine samples
// the ready-list head, which may already be the incoming task.
void nxsched_process_taskload_ticks(struct tcb_s *tcb, clock_t ticks);

static void account(struct tcb_s *running)
{
    nxsched_process_taskload_ticks(running, rd32_elapsed_load_ticks());
}
#endif

void rd32_finish_exit(void)
{
    // nxtask_exit can merge pending tasks. Take the final head only after
    // teardown and replace the stale running pointer before trapping.
#ifdef CONFIG_SCHED_CPULOAD_EXTCLK
    account(g_running_tasks[this_cpu()]);
#endif
    nxtask_exit();
    g_running_tasks[this_cpu()] = this_task();
}

static bool valid_frame(uintptr_t base, size_t size, const uintreg_t *frame)
{
    uintptr_t address = (uintptr_t)frame;
    if (!base || (address & (STACKFRAME_ALIGN - 1)) || address < base ||
        size < XCPTCONTEXT_SIZE || address - base > size - XCPTCONTEXT_SIZE)
        return false;

    uintptr_t sp = up_getusrsp(frame);
    return !(sp & (STACKFRAME_ALIGN - 1)) && sp > base && sp - base <= size;
}

bool rd32_task_frame(const struct tcb_s *task, const uintreg_t *frame)
{
    return valid_frame((uintptr_t)task->stack_base_ptr, task->adj_stack_size,
                       frame);
}

static void fault(uintreg_t *frame, uintreg_t cause, uintreg_t value,
                  const char *message)
{
    rd32_report_fault(cause, value, frame[REG_PC]);
    PANIC_WITH_REGS(message, frame);
    for (;;)
    {
    }
}

uintreg_t *rd32_dispatch(uintreg_t *frame, uintreg_t cause, uintreg_t value)
{
    in_handler = true;
    struct tcb_s *from = g_running_tasks[this_cpu()];
    uintptr_t base = up_get_intstackbase(this_cpu());
    bool restore = (uintptr_t)frame - base < CONFIG_ARCH_INTERRUPTSTACK;
    bool request = cause == ILLEGAL_INSTRUCTION && value == RD32_SWITCH_WORD &&
                   frame[REG_PC] == (uintptr_t)rd32_switch;
    if (restore)
    {
        // Exit and signal return have already installed the selected
        // task's frame. Never replace it with this temporary frame.
        if (!valid_frame(base, CONFIG_ARCH_INTERRUPTSTACK, frame) || !request ||
            frame[REG_ARG0] != RD32_RESTORE ||
            frame[REG_SP] != base + CONFIG_ARCH_INTERRUPTSTACK ||
            frame[REG_IE] || from != this_task())
            fault(frame, cause, value, "Unexpected trap on IRQ stack");
    }
    else
    {
        if (!rd32_task_frame(from, frame))
            fault(frame, cause, value, "Invalid interrupted stack");
        from->xcp.regs = frame;
        if (cause == EXTERNAL_INTERRUPT)
        {
            int irq = rd32_pending_irq();
            if (irq >= 0)
                irq_dispatch(irq, frame);
        }
        else if (!request || frame[REG_ARG0] != RD32_SWITCH)
        {
            fault(frame, cause, value, "Unexpected trap");
        }
    }

    struct tcb_s *to = this_task();
    uintreg_t *resume = to->xcp.regs;
    if (!rd32_task_frame(to, resume))
        fault(frame, cause, value, "Invalid resume stack");

    // Keep the faulting PC intact until both frames are known to be valid.
    if (request && !restore)
        frame[REG_PC] += sizeof(uintreg_t);
#ifdef CONFIG_SCHED_CPULOAD_EXTCLK
    // Charge interrupt handling to the interrupted context. Also account
    // ticks without a switch, so a busy loop cannot freeze /proc/cpuload.
    account(from);
#endif
    if (from != to || restore)
    {
        nxsched_switch_context(from, to);
        g_running_tasks[this_cpu()] = to;
    }
    to->xcp.regs = NULL;
    in_handler = false;
    return resume;
}
