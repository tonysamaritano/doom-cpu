#include <nuttx/arch.h>
#include <nuttx/sched.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>

static const uint32_t pattern = 0xdeadbeef;

struct usage
{
    unsigned used, available;
};

static struct usage child;
static unsigned exits;

void __real_up_initial_state(struct tcb_s *tcb);
void __real_up_release_stack(struct tcb_s *tcb, uint8_t type);

void __wrap_up_initial_state(struct tcb_s *tcb)
{
    // The idle stack is already live. Fill new stacks before the port
    // writes the initial frame. NuttX may still reserve space below it.
    if (tcb->pid != IDLE_PROCESS_ID)
    {
        uint32_t *base = tcb->stack_base_ptr;
        for (size_t i = 0; i < tcb->adj_stack_size / sizeof(*base); ++i)
            base[i] = pattern;
    }
    __real_up_initial_state(tcb);
}

static struct usage measure(const struct tcb_s *tcb, size_t allocation)
{
    // At this point stack_base_ptr excludes TLS and arguments.
    const uint32_t *base = tcb->stack_base_ptr;
    size_t bytes = tcb->adj_stack_size;
    if (bytes > allocation || bytes % sizeof(*base) ||
        (uintptr_t)base + bytes != (uintptr_t)tcb->stack_alloc_ptr + allocation)
        return (struct usage){0};

    size_t free_words = 0;
    while (free_words < bytes / sizeof(*base) && base[free_words] == pattern)
        ++free_words;
    return (struct usage){bytes - free_words * sizeof(*base), bytes};
}

void __wrap_up_release_stack(struct tcb_s *tcb, uint8_t type)
{
    if (tcb->stack_alloc_ptr)
    {
        child = measure(tcb, CONFIG_SYSTEM_NSH_STACKSIZE);
        ++exits;
    }
    __real_up_release_stack(tcb, type);
}

// Only this image substitutes a measurement for the uptime command.
struct nsh_vtbl_s;
int __wrap_cmd_uptime(struct nsh_vtbl_s *vtbl, int argc, char **argv)
{
    struct usage shell = measure(nxsched_self(), CONFIG_INIT_STACKSIZE);
    dprintf(1, "shell=%u/%u child=%u/%u exits=%u\n", shell.used,
            shell.available, child.used, child.available, exits);
    return 0;
}
