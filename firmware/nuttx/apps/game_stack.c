#include <nuttx/config.h>
#include <nuttx/sched.h>
#include <sched.h>
#include <spawn.h>
#include <stdint.h>

#include "game.h"

static _Alignas(STACKFRAME_ALIGN) unsigned char stack[GAME_STACK_SIZE]
    __attribute__((section(".app_stack")));
static volatile uint32_t *guard;
static const uint32_t pattern = 0x421695ef;

// A supervisor can supply the stack directly when it serializes launches
// and waits for each child's teardown. The standalone shell uses the hook.
#ifdef CONFIG_MMCSD
int game_spawn(const char *name, main_t entry)
#else
int doom_spawn(main_t entry)
#endif
{
    posix_spawnattr_t attr;
    int err = posix_spawnattr_init(&attr);
    if (err)
        return -err;
    err = posix_spawnattr_setstacksize(&attr, sizeof(stack));
    if (!err)
        err = posix_spawnattr_setstackaddr(&attr, stack);
#ifndef CONFIG_MMCSD
    const char *name = "doom";
#endif
    int pid = err ? -err : task_spawn(name, entry, NULL, &attr, NULL, NULL);
    posix_spawnattr_destroy(&attr);
    return pid;
}

int __real_task_spawn(const char *, main_t, const posix_spawn_file_actions_t *,
                      const posix_spawnattr_t *, char *const[], char *const[]);

// exec_builtin passes argv without the command name. Leave usage errors
// and duplicate calls on their own stacks so they can report the reason.
int __wrap_task_spawn(const char *name, main_t entry,
                      const posix_spawn_file_actions_t *actions,
                      const posix_spawnattr_t *attr, char *const argv[],
                      char *const envp[])
{
    static bool claimed;
    if (entry != doom_main || !attr || (argv && argv[0]))
        return __real_task_spawn(name, entry, actions, attr, argv, envp);

    // Claim before task creation writes TLS and the first register frame.
    // A successful spawn owns this allocation until the next boot.
    sched_lock();
    bool first = !claimed;
    claimed = true;
    sched_unlock();
    if (!first)
        return __real_task_spawn(name, entry, actions, attr, argv, envp);

    posix_spawnattr_t launch = *attr;
    int err = posix_spawnattr_setstacksize(&launch, sizeof(stack));
    if (!err)
        err = posix_spawnattr_setstackaddr(&launch, stack);
    int pid =
        err ? -err
            : __real_task_spawn(name, entry, actions, &launch, argv, envp);
    if (pid < 0)
    {
        sched_lock();
        claimed = false;
        sched_unlock();
    }
    return pid;
}

bool doom_stack_start(void)
{
    // TLS and arguments are below the adjusted base. Check one saved
    // frame above them, where a downward overflow reaches it first.
    const struct tcb_s *task = nxsched_self();
    if (task->stack_alloc_ptr != stack || (task->flags & TCB_FLAG_FREE_STACK) ||
        task->adj_stack_size < XCPTCONTEXT_SIZE ||
        task->adj_stack_size > sizeof(stack) ||
        (uintptr_t)task->stack_base_ptr + task->adj_stack_size !=
            (uintptr_t)stack + sizeof(stack))
        return false;

    guard = task->stack_base_ptr;
    for (unsigned i = 0; i < XCPTCONTEXT_REGS; ++i)
        guard[i] = pattern;
    return true;
}

bool doom_stack_intact(void)
{
    for (unsigned i = 0; i < XCPTCONTEXT_REGS; ++i)
        if (guard[i] != pattern)
            return false;
    return true;
}
