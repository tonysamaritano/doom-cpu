#include "session.h"
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static volatile enum session_state state;
// These descriptors live outside the deferred .data and .bss prefixes.
static struct game_image builtin, selected;

void session_menu(void)
{
    sched_lock();
    selected = (struct game_image){0};
    state = MENU;
    sched_unlock();
}

void session_open(struct game_image image)
{
    builtin = image;
    session_menu();
}

bool session_claim(enum session_state next)
{
    sched_lock();
    bool available = state == MENU &&
                     (next == REQUESTED || next == LIBRARY || next == TRANSFER);
    if (available)
    {
        if (next == REQUESTED)
            selected = builtin;
        state = next;
    }
    sched_unlock();
    return available;
}

// Library is synchronous and owned by the supervisor. Compare the closed
// file's DDR bytes with the complete, verified release outside the lock.
bool session_select(const uint8_t *bytes, size_t size)
{
    if (state != LIBRARY || !bytes || !size || size != builtin.size ||
        memcmp(bytes, builtin.bytes, size) != 0)
        return false;
    selected = (struct game_image){bytes, size, builtin.name};
    state = REQUESTED;
    return true;
}

bool session_begin(void)
{
    if (state != REQUESTED)
        return false;
    state = ACTIVE;
    return true;
}

struct game_image session_image(void)
{
    return selected;
}

bool session_offline(void)
{
    return state == OFF;
}

void session_close(void)
{
    state = OFF;
}

void session_fault(void)
{
    session_close();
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

static bool request_stop(void)
{
    sched_lock();
    bool playing = state == ACTIVE;
    if (playing)
        state = STOPPING;
    sched_unlock();
    return playing;
}

int doom_main(int argc, char **argv)
{
    bool stop = argc == 2 && !strcmp(argv[1], "quit");
    if (argc != 1 && !stop)
    {
        puts("Usage: doom [quit]");
        return EXIT_FAILURE;
    }
    bool available = stop ? request_stop() : session_claim(REQUESTED);
    if (!available)
        puts(session_offline() ? "Console unavailable. Reset required."
                               : "Console busy");
    return available ? EXIT_SUCCESS : EXIT_FAILURE;
}
