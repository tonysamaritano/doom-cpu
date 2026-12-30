/* NuttShell is always available. Its built-in posts a request. Only the
 * supervisor can lend scratch, the private heap and graphics to a child. */
#include "supervisor.h"
#include "console_endpoint.h"
#include "devices.h"
#include "game.h"
#include "irq_timer.h"
#include "launcher.h"
#include "monitor.h"
#include "protocol.h"
#include "session.h"
#ifdef TBT_STORAGE
#include "storage.h"
#include "volume.h"
#endif
#include <errno.h>
#include <nuttx/config.h>
#include <nuttx/sched.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

static volatile enum
{
    STARTING,
    GUARDED,
    READY,
    BAD_STACK
} child;

static int session_game(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    if (!doom_stack_start())
    {
        child = BAD_STACK;
        return EXIT_FAILURE;
    }
    child = GUARDED;
    doom_prepare_memory();
    child = READY;
    return doom_run();
}

static bool retired(int pid)
{
    // NuttX wakes waitpid before the task finishes closing files and
    // sockets. Only removal of the TCB makes scratch safe to lend again.
    int rc;
    do
        rc = waitpid(pid, NULL, 0);
    while (rc < 0 && errno == EINTR);
    if (rc != pid && !(rc < 0 && errno == ECHILD))
        return false;
    uint64_t start = timer_ticks();
    while (nxsched_get_tcb(pid))
    {
        if (timer_ticks() - start >= 2ULL * IRQ_TIMER_HZ)
            return false;
        usleep(10000);
    }
    return true;
}

// NuttX also checks sockets in TIME_WAIT when binding. A fresh listener
// would exclude the next game for two minutes. Spawn inherits this descriptor.
static int listener = -1;

int session_listener(void)
{
    return listener;
}

static void start_listener(void)
{
    if (listener >= 0)
        return;
    listener = console_endpoint(SOCK_STREAM, STREAM_SESSION);
    if (listener >= 0 && listen(listener, 1) < 0)
    {
        close(listener);
        listener = -1;
    }
}

static bool run_game(void)
{
    child = STARTING;
    if (!game_heap_open())
    {
        puts("Game heap unavailable");
        return true;
    }
    start_listener();
    int pid = doom_spawn(session_game);
    if (pid > 0)
    {
        printf("TBT GAME %d\n", pid);
        if (!retired(pid))
            return false;
        // A cancelled startup can leave uninitialized globals. Never call
        // into those objects or release memory after an unsafe teardown.
        if (child == READY && !doom_release())
            return false;
        if (child == BAD_STACK || (child != STARTING && !doom_stack_intact()))
        {
            launcher_error();
            return false;
        }
    }
    else
        puts("Game spawn failed");
    game_heap_close();
    return true;
}

static bool bypass;
static void show_home(bool boot)
{
    bypass = !launcher_home(boot);
    if (bypass)
        puts("Display unavailable. Use the shell.");
}

static int supervise(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    for (;;)
    {
        launcher_wait(bypass);
#ifdef TBT_STORAGE
        if (session_action() == REQUESTED ||
            storage_run(session_action(), !bypass))
#endif
        {
            if (!session_begin() || !run_game() || session_offline())
                session_fault();
            telemetry_report();
        }
        show_home(false);
#ifdef TBT_STORAGE
        volume_home();
#endif
        session_menu();
        puts("TBT HOME");
    }
}

void __real_nsh_initialize(void);

void __wrap_nsh_initialize(void)
{
    if (!devices_start(&bypass))
    {
        puts("Console devices unavailable. Use the shell.");
        __real_nsh_initialize();
        return;
    }
#ifdef TBT_COLD
    if (!cold_load(bypass))
    {
        devices_stop();
        puts("Game data failed verification. Reset with SW3 for recovery.");
        __real_nsh_initialize();
        return;
    }
    if (!bypass)
        show_home(false);
#else
    if (!bypass)
        show_home(true);
#endif
#ifdef TBT_STORAGE
    // Draw the splash before probing removable media. NSH must also
    // have a mount when SW2 bypasses the dashboard.
    volume_home();
#endif
    __real_nsh_initialize();
    session_open(builtin_image());
    if (task_create("launcher", CONFIG_SYSTEM_NSH_PRIORITY,
                    CONFIG_SYSTEM_NSH_STACKSIZE, supervise, NULL) < 0)
    {
        session_close();
        devices_stop();
        puts("Launcher unavailable");
    }
}
