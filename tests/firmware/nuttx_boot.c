#include <assert.h>
#include <nuttx/arch.h>
#include <nuttx/board.h>
#include <nuttx/clock.h>
#include <nuttx/panic_notifier.h>
#include <nuttx/version.h>
#include <unistd.h>

#include "nuttx_test.h"

extern uint32_t __irq_guard[], __irq_base[], __irq_top[];
extern uint32_t __idle_guard[], __idle_base[], __idle_top[];
static const uint32_t *idle_stack;

static const uint32_t *first_used(const uint32_t *base, const uint32_t *top)
{
    while ((uintptr_t)base < (uintptr_t)top && *base == 0xdeadbeef)
        ++base;
    return base;
}

static void depth(const uint32_t *base, const uint32_t *top)
{
    size_t bytes = (uintptr_t)top - (uintptr_t)first_used(base, top);
    for (unsigned shift = 32; shift; shift -= 4)
        up_putc("0123456789abcdef"[(bytes >> (shift - 4)) & 15]);
}

static void report(void)
{
    up_irq_save();
    up_puts("\nIdle=");
    depth(idle_stack, __idle_top);
    up_puts(" IRQ=");
    depth(__irq_base, __irq_top);
    up_puts(first_used(__idle_guard, __idle_base) == __idle_base &&
                    first_used(__irq_guard, __irq_base) == __irq_base
                ? " guards intact\n"
                : " guard damaged\n");
    up_puts("OK\n");
}

static void panic_report(void)
{
    up_puts("\nPANIC");
    report();
}

// PANIC_TASK runs before the dump. Only a task assertion returns from
// _assert. Fatal assertions report through the final notifier instead.
extern void __real__assert(const char *file, int line, const char *msg,
                           void *regs);
void __wrap__assert(const char *file, int line, const char *msg, void *regs)
{
    __real__assert(file, line, msg, regs);
    panic_report();
}

static int panic_event(struct notifier_block *block, unsigned long action,
                       void *data)
{
    if (action == PANIC_KERNEL_FINAL)
        panic_report();
    return 0;
}

static struct notifier_block notifier = {.notifier_call = panic_event};
extern void boot_action(void);
extern void task_action(void);

void boot_continue(void)
{
    up_puts("AppBringUp\n");
}

void boot_panic(void)
{
    PANIC();
}

// A fault in an ordinary task must report the interrupted PC, even when
// panic handling itself runs on the interrupt stack.
__asm__(".text\n"
        ".globl bad_load\n"
        "bad_load:\n"
        "lw r3, -4(r0)\n"
        "ret\n");

void awake(void)
{
    up_puts("Awake");
}

void board_late_initialize(void)
{
    idle_stack = nxsched_get_tcb(IDLE_PROCESS_ID)->stack_base_ptr;
    panic_notifier_chain_register(&notifier);
    boot_action();
}

int main(int argc, char **argv)
{
    static const char banner[] = "NuttX " CONFIG_VERSION_STRING "\n";
    CHECK(getpid() > 0 && !up_interrupt_context());
    CHECK(write(STDOUT_FILENO, banner, sizeof(banner) - 1) ==
          sizeof(banner) - 1);
    clock_t start = clock_systime_ticks();
    CHECK(usleep(2 * USEC_PER_TICK) == 0);
    CHECK(clock_systime_ticks() - start >= 2);
    task_action();
    report();
    for (;;)
    {
    }
}
