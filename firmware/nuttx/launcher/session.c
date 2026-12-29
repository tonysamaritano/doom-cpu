#include "session.h"
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static volatile enum session_state state;

void session_set(enum session_state next)
{
    state = next;
}

bool session_offline(void)
{
    return state == OFF;
}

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
