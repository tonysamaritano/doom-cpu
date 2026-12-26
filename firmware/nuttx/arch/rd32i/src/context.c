#include <nuttx/sched.h>

uintptr_t up_getusrpc(const void *context)
{
    // The profiler passes NULL while sampling the interrupted task.
    const uintreg_t *frame = context ? context : (const void *)running_regs();
    return frame[REG_PC];
}
