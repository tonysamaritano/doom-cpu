#include "launcher.h"
#include "console_keys.h"
#include "foreground.h"
#include "menu.h"
#include "supervisor.h"
#include <sched.h>
#include <stdio.h>
#include <unistd.h>

// Bit positions at the console input register, in physical button order.
enum
{
    SELECT = 1 << BUTTON_FIRE,
    BACK = 1 << BUTTON_FORWARD,
    NEXT = 1 << BUTTON_RIGHT,
    PREVIOUS = 1 << BUTTON_LEFT
};
enum
{
    KEYS = SELECT | BACK | NEXT | PREVIOUS
};

// A complete tap belongs to the launcher. A key held at entry, a chord
// or a lost transition must not confirm a launch or fire in the game.
static unsigned tap(unsigned *held)
{
    unsigned candidate = 0;
    for (;;)
    {
        if (session_requested() || session_quitting())
            return 0;
        struct button_sample sample;
        enum button_result result = foreground_take(DASHBOARD, &sample);
        if (result == BUTTON_EMPTY)
        {
            usleep(10000);
            continue;
        }
        unsigned keys = sample.held & KEYS;
        if (result == BUTTON_RESYNC)
            candidate = 0;
        else if (!*held)
            candidate = keys;
        else if (keys && keys != *held)
            candidate = 0;
        *held = keys;
        if (!keys && candidate)
            return candidate;
    }
}

static unsigned held;

static bool present(enum page page)
{
    if (!foreground_idle(DASHBOARD))
        return false;
    // Keep a shell kill out of LVGL's temporary allocations and globals.
    // The single-threaded software draw has no waits or I/O.
    sched_lock();
    menu_open(foreground_pixels(DASHBOARD));
    menu_draw(page);
    menu_close();
    sched_unlock();
    foreground_present(DASHBOARD, false);
    if (!foreground_idle(DASHBOARD))
        return false;
    printf("TBT %u\n", (unsigned)page);
    return true;
}

static bool display(enum page page)
{
    if (!foreground_menu())
        return false;
    for (unsigned i = 0; i < 256; ++i)
        foreground_color(DASHBOARD, i, menu_color(i));
    held = 0;
    return present(page);
}

bool launcher_home(void)
{
    return display(PLAY);
}

void launcher_error(void)
{
    display(RESET_NEEDED);
}

bool launcher_pause(void)
{
    enum page page = RESUME;
    if (!display(page))
        return false;
    puts("TBT PAUSED");
    for (;;)
    {
        unsigned key = tap(&held);
        if (!key)
            return false;
        if (key == BACK || key == SELECT)
            return key == BACK || page == RESUME;
        if (key != NEXT && key != PREVIOUS)
            continue;
        page = page == RESUME ? QUIT_GAME : RESUME;
        if (!present(page))
            return false;
    }
}

void launcher_wait(bool bypass)
{
    enum page page = PLAY;
    for (;;)
    {
        if (bypass)
        {
            if (session_requested())
                return;
            usleep(20000);
            continue;
        }
        unsigned key = tap(&held);
        if (!key || (page == PLAY && key == SELECT))
            return;
        if (page == DETAILS || page == TERMINAL)
        {
            if (key != BACK)
                continue;
            page = page == DETAILS ? INFO : PLAY;
        }
        else if (key == SELECT)
            page = page == INFO ? DETAILS : TERMINAL;
        else if (key == NEXT || key == PREVIOUS)
            page = (page + (key == NEXT ? 1 : CHOICE_COUNT - 1)) % CHOICE_COUNT;
        else
            continue;
        if (!present(page))
        {
            puts("Display unavailable. Use the shell.");
            bypass = true;
        }
        else if (page == PLAY)
            puts("TBT HOME");
    }
}
