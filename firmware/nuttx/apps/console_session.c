#include <nuttx/config.h>
#include <sched.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#include "serial.h"

#ifdef CONFIG_RD32_GAME
#include "buttons.h"
#include "game.h"

static pid_t owner;
static bool ready;

int doom_main(int argc, char **argv)
{
    (void)argv;
    static bool started;
    if (argc != 1)
    {
        puts("Usage: doom");
        return EXIT_FAILURE;
    }

    // Claim before allocating the zone. A failed start still uses the
    // engine's single initialization, even after the owner has exited.
    sched_lock();
    bool first = !started;
    if (first)
    {
        started = true;
        owner = getpid();
    }
    sched_unlock();
    if (!first)
    {
        puts("Reboot to run Doom again");
        return EXIT_FAILURE;
    }
    doom_prepare_memory();
    ready = true;
    return doom_run();
}
#endif

void __real__exit(int status) __attribute__((noreturn));

// Return, exit and the signals sent by NSH kill all reach _exit on
// NuttX 13.1.1. The game runs alone in its task group, so no sibling
// can cancel it through nxtask_delete.
void __wrap__exit(int status)
{
#ifdef CONFIG_RD32_GAME
    if (owner && owner == getpid())
    {
        owner = 0;
        // The producer starts at boot. Only a prepared engine can safely
        // inspect its own state or have graphics work to drain.
        if (!ready)
            rd32_buttons_stop();
        else if (!doom_release() && status == EXIT_SUCCESS)
            status = EXIT_FAILURE;
    }
#endif
    rd32_serial_release();
    __real__exit(status);
}
