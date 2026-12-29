/* NuttShell is always available. Its built-in posts a request. Only the
 * supervisor can lend scratch, the private heap and graphics to a child. */
#include "supervisor.h"
#include "console_endpoint.h"
#include "game.h"
#include "irq_timer.h"
#include "launcher.h"
#ifdef TBT_DASHBOARD
#include "monitor.h"
#endif
#include "protocol.h"
#include "soc.h"
#include <errno.h>
#include <nuttx/config.h>
#include <nuttx/sched.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static volatile enum
{
    OFF,
    MENU,
    REQUESTED,
    ACTIVE,
    STOPPING
} state;
static volatile enum
{
    STARTING,
    GUARDED,
    READY,
    BAD_STACK
} child;

void session_fault(void)
{
    state = OFF;
    puts("Console unavailable. Reset required.");
    exit(EXIT_FAILURE);
}

bool session_requested(void)
{
    return state == REQUESTED;
}

bool session_quitting(void)
{
    return state == STOPPING;
}

int doom_main(int argc, char **argv)
{
    bool stop = argc == 2 && !strcmp(argv[1], "quit");
    if (argc != 1 && !stop)
    {
        puts("Usage: doom [quit]");
        return EXIT_FAILURE;
    }
    sched_lock();
    bool offline = state == OFF;
    bool available = state == (stop ? ACTIVE : MENU);
    if (available)
        state = stop ? STOPPING : REQUESTED;
    sched_unlock();
    if (!available)
        puts(offline ? "Console unavailable. Reset required." : "Console busy");
    return available ? EXIT_SUCCESS : EXIT_FAILURE;
}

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
        state = ACTIVE;
        if (!run_game() || state == OFF)
            session_fault();
#ifdef TBT_DASHBOARD
        telemetry_report();
#endif
        show_home(false);
        state = MENU;
        puts("TBT HOME");
    }
}

void __real_nsh_initialize(void);

void __wrap_nsh_initialize(void)
{
    const volatile uint32_t *pins = (const volatile uint32_t *)INPUTS_BASE;
    bypass = (*pins & (1u << 3)) != 0;
#ifdef TBT_COLD
    if (!cold_load(bypass))
    {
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
    __real_nsh_initialize();
    state = MENU;
    if (task_create("launcher", CONFIG_SYSTEM_NSH_PRIORITY,
                    CONFIG_SYSTEM_NSH_STACKSIZE, supervise, NULL) < 0)
    {
        state = OFF;
        puts("Launcher unavailable");
    }
}
