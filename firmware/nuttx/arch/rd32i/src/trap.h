#pragma once

#include <arch/irq.h>

// Writing the read-only trap_cause CSR is illegal. Only the switch site
// uses this exception as a scheduler request.
#define RD32_SWITCH_WORD 0x00201013
#define RD32_SWITCH 0
#define RD32_RESTORE 1

#ifndef __ASSEMBLY__
#include <nuttx/compiler.h>

struct tcb_s;
bool rd32_task_frame(const struct tcb_s *task, const uintreg_t *frame);
void rd32_switch(uintreg_t request);
void rd32_finish_exit(void);
void rd32_restore(void) noreturn_function;
void rd32_report_fault(uintreg_t cause, uintreg_t value, uintreg_t pc);
#endif
