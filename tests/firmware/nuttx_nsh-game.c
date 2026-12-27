#include <errno.h>
#include <nuttx/config.h>
#include <nuttx/sched.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "game.h"
#include "soc.h"

// The shell launches the real entry point. Stand in for the renderer so
// the ROM upload and task lifetime checks need no game data.
static pid_t player;
static unsigned starts, releases, foreign;
static bool playing;
static enum
{
    NORMAL,
    EXPLICIT_EXIT,
    FAILED_RETURN,
    FAILED_SPAWN,
    MISSING_STACK,
    DAMAGED_LOW,
    DAMAGED_HIGH,
    BELOW_STACK
} outcome;

int __real_up_use_stack(struct tcb_s *, void *, size_t);
int __wrap_up_use_stack(struct tcb_s *task, void *stack, size_t size)
{
    // Fail in NuttX task initialization, after the session took the claim.
    if (outcome == FAILED_SPAWN && (uintptr_t)stack == SCRATCH_BASE)
    {
        outcome = NORMAL;
        return -ENOMEM;
    }
    return __real_up_use_stack(task, stack, size);
}

int __real_posix_spawnattr_setstackaddr(posix_spawnattr_t *, void *);
int __wrap_posix_spawnattr_setstackaddr(posix_spawnattr_t *attr, void *stack)
{
    if (outcome == MISSING_STACK)
        return 0;
    return __real_posix_spawnattr_setstackaddr(attr, stack);
}

// Pin the store PC independently of compiler instruction selection.
void below_stack(void *base);
__asm__(".text\n"
        ".globl below_stack\n"
        "below_stack:\n"
        "sw r0, -4(r3)\n"
        "ret\n");

int doom_run(void)
{
    if (outcome == BELOW_STACK)
        below_stack(nxsched_self()->stack_alloc_ptr);
    if (outcome == DAMAGED_LOW || outcome == DAMAGED_HIGH)
    {
        volatile uint32_t *guard = nxsched_self()->stack_base_ptr;
        guard[outcome == DAMAGED_LOW ? 0 : XCPTCONTEXT_REGS - 1] ^= 1;
    }
    ++starts;
    player = getpid();
    puts("Starting");
    usleep(120000);
    playing = true;
    puts("Playing");
    usleep(120000);
    if (outcome == EXPLICIT_EXIT)
        exit(EXIT_FAILURE);
    if (outcome == FAILED_RETURN)
    {
        puts("Returning failure");
        return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
}

bool doom_release(void)
{
    if (!player || player != getpid())
        ++foreign;
    ++releases;
    player = 0;
    return true;
}

// Select a failure before launch. After launch, observe only.
struct nsh_vtbl_s;
int __wrap_cmd_uptime(struct nsh_vtbl_s *vtbl, int argc, char **argv)
{
    (void)vtbl;
    if (!starts)
    {
        const char *mode = argc == 2 ? argv[1] : "";
        if (!strcmp(mode, "retry"))
            outcome = FAILED_SPAWN;
        else if (!strcmp(mode, "missing"))
            outcome = MISSING_STACK;
        else if (!strcmp(mode, "guard"))
            outcome = DAMAGED_LOW;
        else if (!strcmp(mode, "guard-high"))
            outcome = DAMAGED_HIGH;
        else if (!strcmp(mode, "deep"))
            outcome = BELOW_STACK;
        else
            outcome = !strcmp(mode, "return") ? FAILED_RETURN : EXPLICIT_EXIT;
    }
    dprintf(1, "started=%u playing=%d owner=%d releases=%u foreign=%u\n",
            starts, playing, (int)player, releases, foreign);
    return 0;
}
