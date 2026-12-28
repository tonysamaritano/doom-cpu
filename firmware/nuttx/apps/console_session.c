#include <nuttx/config.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <syslog.h>
#include <unistd.h>

#include "serial.h"

#if defined(CONFIG_RD32_GAME) && !defined(TBT_LAUNCHER)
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

    // Only the task with the reserved stack can start the engine.
    // A failed initialization still consumes the single run.
    if (started)
    {
        puts("Reboot to run Doom again");
        return EXIT_FAILURE;
    }
    if (!doom_stack_start())
    {
        puts("Doom needs its scratch stack");
        return EXIT_FAILURE;
    }
    started = true;
    owner = getpid();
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
#if defined(CONFIG_RD32_GAME) && !defined(TBT_LAUNCHER)
    if (owner && owner == getpid())
    {
        owner = 0;
        // The producer starts at boot. Only a prepared engine can safely
        // inspect its own state or have graphics work to drain.
        if (!ready)
            rd32_buttons_stop();
        else if (!doom_release() && status == EXIT_SUCCESS)
            status = EXIT_FAILURE;
        if (!doom_stack_intact())
        {
            syslog(LOG_ERR, "Doom stack overflow\n");
            if (status == EXIT_SUCCESS)
                status = EXIT_FAILURE;
        }
    }
#endif
    rd32_serial_release();
    __real__exit(status);
}
