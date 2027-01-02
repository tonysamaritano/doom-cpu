#include "launcher.h"
#include "console_keys.h"
#include "foreground.h"
#include "menu.h"
#include "monitor.h"
#include "session.h"
#ifdef TBT_STORAGE
#include "storage.h"
#endif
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
    KEYS = SELECT | BACK | NEXT | PREVIOUS,
    DISPLAY_ERROR = 1 << BUTTON_COUNT
};

// A complete tap belongs to the launcher. A key held at entry, a chord
// or a lost transition must not confirm a launch or fire in the game.
static unsigned tap(unsigned *held, bool (*refresh)(void))
{
    unsigned candidate = 0;
    for (;;)
    {
        if (session_quitting() ||
            (session_requested() && session_action() != BROWSE))
            return 0;
        struct button_sample sample;
        enum button_result result = foreground_take(DASHBOARD, &sample);
        if (result == BUTTON_EMPTY)
        {
            if ((refresh && !refresh()) || !foreground_refresh())
                return DISPLAY_ERROR;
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

static bool submit(void)
{
    foreground_present(DASHBOARD);
    return foreground_idle(DASHBOARD);
}

static struct readings readings;
static enum instrument channel;
static bool frozen;

static bool show_readings(void)
{
    monitor_draw(foreground_pixels(DASHBOARD), &readings, channel, frozen);
    return submit();
}

static bool refresh_readings(void)
{
    if (!telemetry_update(&readings))
        return true;
    // A disconnected meter may have dropped out of the rotation.
    if (!monitor_available(&readings, channel))
        channel = POWER;
    return show_readings();
}

// Run inside the launcher task and reuse its tap filter. Never poll during
// play, pause or normal navigation. A shell launch still preempts the menu.
static bool instruments(void)
{
    channel = CORE;
    frozen = false;
    readings = (struct readings){0};
    telemetry_start();
    for (unsigned i = 0; i < monitor_colors(); ++i)
        foreground_color(DASHBOARD, i, monitor_color(i));
    for (;;)
    {
        if (!show_readings())
            return false;
        unsigned key = tap(&held, frozen ? NULL : refresh_readings);
        if (key == DISPLAY_ERROR)
            return false;
        if (key == BACK || !key)
            break;
        if (key == NEXT || key == PREVIOUS)
            channel = monitor_step(&readings, channel, key == NEXT);
        if (key == SELECT && readings.delta[CYCLES])
        {
            frozen = !frozen;
            if (!frozen)
            {
                readings.delta[CYCLES] = 0;
                readings.power.power_count = readings.power.thermal_count = 0;
                telemetry_start();
            }
        }
    }
    for (unsigned i = 0; i < monitor_colors(); ++i)
        foreground_color(DASHBOARD, i, menu_color(i));
    return true;
}

// Every animation has a fixed end. The idle menu waits on input and
// does no work while the game owns the panel.
static bool splash(void)
{
    menu_open(foreground_pixels(DASHBOARD));
    bool ok = true;
    for (unsigned n = 0; n <= LOAD_CELLS; n += 5)
    {
        menu_splash(n);
        if (!submit())
        {
            ok = false;
            break;
        }
        usleep(90000);
    }
    menu_close();
    return ok;
}

static bool pan(enum page from, enum page to)
{
    menu_open(foreground_pixels(DASHBOARD));
    bool ok = true;
    for (unsigned step = 1; step < PAN_STEPS; ++step)
    {
        menu_pan(from, to, step);
        if (!submit())
        {
            ok = false;
            break;
        }
    }
    menu_close();
    return ok;
}

static bool paint(enum page page)
{
    if (!foreground_idle(DASHBOARD))
        return false;
    // Keep a shell kill from interrupting a pause repaint while the
    // renderer holds the shared frame pointer. Submit outside the lock.
    sched_lock();
    menu_open(foreground_pixels(DASHBOARD));
    menu_draw(page);
#ifdef TBT_STORAGE
    if (page == PLAY)
        menu_installed(storage_catalog());
#endif
    menu_close();
    sched_unlock();
    return submit();
}

static bool present(enum page page)
{
    if (!paint(page))
        return false;
    printf("TBT %u\n", (unsigned)page);
    return true;
}

static bool display(enum page page, bool boot)
{
    if (!foreground_menu())
        return false;
    for (unsigned i = 0; i < 256; ++i)
        foreground_color(DASHBOARD, i, menu_color(i));
    held = 0;
    if (boot && !splash())
        return false;
    return present(page);
}

bool launcher_home(bool boot)
{
    return display(PLAY, boot);
}

void launcher_error(void)
{
    display(RESET_NEEDED, false);
}

static unsigned wait_key(bool timed, bool pause)
{
    if (timed)
        telemetry_wait();
    unsigned key = tap(&held, NULL);
    if (timed)
        telemetry_wait_done(pause);
    return key;
}

bool launcher_pause(void)
{
    enum page page = RESUME;
    if (!display(page, false))
        return false;
    puts("TBT PAUSED");
    for (;;)
    {
        unsigned key = wait_key(true, true);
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

#ifdef TBT_STORAGE
// Finish the already-visible Home screen after the initial SD probe.
// Preserve queued input and do not replay the splash or Home marker.
void launcher_indexed(void)
{
    paint(PLAY);
}

enum library_key launcher_library_key(void)
{
    unsigned key = tap(&held, NULL);
    return key == SELECT     ? LIB_OPEN
           : key == NEXT     ? LIB_NEXT
           : key == PREVIOUS ? LIB_PREV
                             : LIB_HOME;
}

bool launcher_cancel(void)
{
    struct button_sample sample;
    while (foreground_take(DASHBOARD, &sample) != BUTTON_EMPTY)
    {
        held = sample.held & KEYS;
        if (held & BACK)
            return true;
    }
    return false;
}
#endif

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
        unsigned key = wait_key(page == PLAY, false);
        if (!key)
            return;
#ifdef TBT_STORAGE
        if (page == PLAY && key == BACK && session_claim(BROWSE))
            return;
#endif
        if (page == PLAY && key == SELECT)
        {
            if (!session_claim(REQUESTED))
                continue;
            menu_open(foreground_pixels(DASHBOARD));
            for (unsigned i = 0; i < LAUNCH_FRAMES; ++i)
            {
                menu_launch(i);
                if (!submit())
                    break;
                if (!i)
                    usleep(120000);
            }
            menu_close();
            return;
        }
        bool ready = true;
        if (page == DETAILS || page == TERMINAL)
        {
            if (key == BACK)
                page = page == DETAILS ? INFO : PLAY;
            else if (page == DETAILS && key == SELECT)
            {
                ready = instruments();
                if (session_requested())
                    return;
            }
            else
                continue;
        }
        else if (key == SELECT)
            page = page == INFO ? DETAILS : TERMINAL;
        else if (key == NEXT || key == PREVIOUS)
        {
            enum page next =
                (page + (key == NEXT ? 1 : CHOICE_COUNT - 1)) % CHOICE_COUNT;
            ready = pan(page, next);
            page = next;
        }
        else
            continue;
        if (!ready || !present(page))
        {
            puts("Display unavailable. Use the shell.");
            bypass = true;
        }
        else if (page == PLAY)
            puts("TBT HOME");
    }
}
