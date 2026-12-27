#pragma once

#include <arch/arch.h>
#include <nuttx/config.h>

// General registers use their hardware numbers. The PC and interrupt mask
// follow r31 in the same frame for preemption and voluntary switches.
#define REG_RA 1
#define REG_SP 2
#define REG_ARG0 3
#define REG_PC 32
#define REG_IE 33
#define XCPTCONTEXT_SIZE                                                       \
    (((REG_IE + 1) * 4 + STACKFRAME_ALIGN - 1) & -STACKFRAME_ALIGN)
#define XCPTCONTEXT_REGS (XCPTCONTEXT_SIZE / 4)

#ifndef __ASSEMBLY__
#include <stdbool.h>
#include <stdint.h>

static inline uintptr_t up_getusrsp(const void *context)
{
    return ((const uintreg_t *)context)[REG_SP];
}

struct xcptcontext
{
    uintreg_t *regs;
#ifdef CONFIG_ENABLE_ALL_SIGNALS
    uintreg_t *saved_regs;
#endif
};

#ifdef __cplusplus
extern "C"
{
#endif
    irqstate_t up_irq_save(void);
    irqstate_t up_irq_enable(void);
    void up_irq_restore(irqstate_t flags);
    uintptr_t up_getsp(void);
    uintptr_t up_getusrpc(const void *context);
    bool up_interrupt_context(void);
    void rd32_install_trap_vector(void);
    int rd32_pending_irq(void);
#ifdef CONFIG_SCHED_CPULOAD_EXTCLK
    uint32_t rd32_elapsed_load_ticks(void);
#endif
    uintreg_t *rd32_dispatch(uintreg_t *frame, uintreg_t cause,
                             uintreg_t value);
#ifdef __cplusplus
}
#endif
#endif
