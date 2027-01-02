#include "session.h"
#ifdef TBT_STORAGE
#include "storage.h"
#endif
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

static bool claim(enum session_state owner, enum session_state next)
{
    sched_lock();
    bool available = state == owner;
    if (available)
    {
        if (next == REQUESTED)
            selected = builtin;
        state = next;
    }
    sched_unlock();
    return available;
}

bool session_claim(enum session_state next)
{
    return (next == REQUESTED || next == LIBRARY || next == TRANSFER ||
            next == BROWSE || next == INSPECT) &&
           claim(MENU, next);
}

bool session_choose(enum session_state next)
{
    return (next == REQUESTED || next == LIBRARY || next == TRANSFER) &&
           claim(BROWSE, next);
}

// Only the supervisor can publish a closed, verified file. Publication
// transfers the complete descriptor across the deferred memory reset.
bool session_publish(struct game_image image)
{
    if (state != LIBRARY || !image.bytes || !image.size || !image.name)
        return false;
    selected = image;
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

enum session_state session_action(void)
{
    return state;
}

bool session_requested(void)
{
    enum session_state action = state;
    return action >= INSPECT && action <= REQUESTED;
}

bool session_quitting(void)
{
    return state == STOPPING;
}

#ifdef TBT_STORAGE
// The supervisor publishes a canonical release name only after verification.
bool session_heretic(void)
{
    return selected.name && !strcmp(selected.name, edition_info(HERETIC).name);
}
#endif

static bool request_stop(bool heretic)
{
    sched_lock();
    bool playing = state == ACTIVE;
#ifdef TBT_STORAGE
    playing = playing && session_heretic() == heretic;
#else
    (void)heretic;
#endif
    if (playing)
        state = STOPPING;
    sched_unlock();
    return playing;
}

#ifdef TBT_STORAGE
int heretic_main(int argc, char **argv)
{
    if (argc == 1)
        return storage_request("heretic", NULL);
    if (argc == 2 && !strcmp(argv[1], "quit"))
        return request_stop(true) ? EXIT_SUCCESS : EXIT_FAILURE;
    puts("Usage: heretic [quit]");
    return EXIT_FAILURE;
}
#endif

int doom_main(int argc, char **argv)
{
    bool stop = argc == 2 && !strcmp(argv[1], "quit");
#ifdef TBT_STORAGE
    if ((argc == 2 && !stop) || (argc == 3 && !strcmp(argv[1], "sd")))
        return storage_request(argv[1], argc == 3 ? argv[2] : NULL);
#endif
    if (argc != 1 && !stop)
    {
        puts("Usage: doom [quit]");
        return EXIT_FAILURE;
    }
    bool available = stop ? request_stop(false) : session_claim(REQUESTED);
    if (!available)
        puts(session_offline() ? "Console unavailable. Reset required."
                               : "Console busy");
    return available ? EXIT_SUCCESS : EXIT_FAILURE;
}
