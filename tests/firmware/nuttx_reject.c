#include <assert.h>
#include <nuttx/irq.h>
#include <nuttx/sched.h>
#include <string.h>

#include "nuttx_test.h"
#include "sched/sched.h"

extern void rd32_switch(uintreg_t request);
static struct tcb_s idle, invalid;
static const char *reason;
static bool published;
static uintptr_t teardown_sp;

// The host obtains the faulting PC from the linked symbol table.
extern void faulting_load(void *live);
__asm__(".text\n"
        ".globl faulting_load\n"
        "faulting_load:\n"
        "lw r3, -4(r0)\n"
        "ret\n");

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

// Require the original frame to reach panic before changing tasks.
void _assert(const char *filename, int line, const char *msg, void *regs)
{
    CHECK(up_interrupt_context() && running_task() == &idle);
    CHECK(regs != NULL && idle.xcp.regs == (published ? regs : NULL));
    CHECK(reason && strcmp(msg, reason) == 0);
    if (teardown_sp)
    {
        CHECK(up_getusrsp(regs) == teardown_sp);
        CHECK(up_getsp() < (uintptr_t)regs);
    }
    up_puts("REJECTED\n");
    for (;;)
    {
    }
}

void reject_resume(void)
{
    reason = "Invalid resume stack";
    published = true;
    g_readytorun.head = (dq_entry_t *)&invalid;
    up_switch_context(&invalid, &idle);
}

void reject_request(void)
{
    rd32_switch(7);
}

void reject_restore(void)
{
    // Even the correct restore number is invalid on a task stack.
    rd32_switch(1);
}

// Reproduce the restore site with only the request number wrong.
extern void wrong_number(void);
__asm__(".text\n"
        ".globl wrong_number\n"
        "wrong_number:\n"
        "la sp, __irq_top\n"
        "li r3, 7\n"
        "jal r1, rd32_switch\n"
        ".long 0\n");

void reject_number(void)
{
    reason = "Unexpected trap on IRQ stack";
    published = false;
    wrong_number();
}

void reject_load(void)
{
    faulting_load(NULL);
}

int __wrap_nxtask_exit(void)
{
    // Keep a live frame above the fault. Resetting SP to the top would
    // place the handler above its register snapshot.
    unsigned char live[512];
    CHECK(!up_interrupt_context() && !up_irq_save());
    teardown_sp = up_getsp();
    faulting_load(live);
    return 0;
}

void reject_teardown(void)
{
    reason = "Unexpected trap on IRQ stack";
    published = false;
    up_exit(0);
}

enum
{
    ILLEGAL = 2,
    WORD = 0x00201013
};

static void synthetic(uintreg_t cause, uintreg_t value, unsigned offset,
                      bool overflow, bool invalid_sp)
{
    _Alignas(STACKFRAME_ALIGN) uintreg_t frame[XCPTCONTEXT_REGS] = {0};
    frame[REG_PC] = (uintptr_t)rd32_switch + offset;
    frame[REG_SP] = invalid_sp ? 0 : (uintptr_t)(frame + XCPTCONTEXT_REGS);
    if (overflow)
        idle.stack_base_ptr = frame + 8;
    if (overflow || invalid_sp)
    {
        reason = "Invalid interrupted stack";
        published = false;
    }
    rd32_dispatch(frame, cause, value);
}

void reject_site(void)
{
    synthetic(ILLEGAL, WORD, 4, false, false);
}

void reject_word(void)
{
    synthetic(ILLEGAL, WORD ^ 1, 0, false, false);
}

void reject_cause(void)
{
    synthetic(5, WORD, 0, false, false);
}

void reject_bounds(void)
{
    synthetic(ILLEGAL, WORD, 0, true, false);
}

void reject_sp(void)
{
    synthetic(ILLEGAL, WORD, 0, false, true);
}

// Link each case separately so the first fault always ends the test.
extern void selected_fault(void);

void __wrap_nx_start(void)
{
    up_initial_state(&idle);
    g_running_tasks[0] = &idle;
    g_readytorun.head = (dq_entry_t *)&idle;
    up_irqinitialize();
    up_irq_save();
    reason = "Unexpected trap";
    published = true;
    selected_fault();
    CHECK(false);
}
