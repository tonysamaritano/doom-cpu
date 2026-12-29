#include "launcher.h"
#include "console_keys.h"
#include "foreground.h"
#include "menu.h"
#ifdef TBT_DASHBOARD
#include "monitor.h"
#endif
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
        if (session_requested() || session_quitting())
            return 0;
        struct button_sample sample;
        enum button_result result = foreground_take(DASHBOARD, &sample);
        if (result == BUTTON_EMPTY)
        {
            if (refresh && !refresh())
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
    foreground_present(DASHBOARD, false);
    return foreground_idle(DASHBOARD);
}

#ifdef TBT_DASHBOARD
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
#endif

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
    if (!submit())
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
#ifdef TBT_DASHBOARD
    if (boot && !splash())
        return false;
#else
    (void)boot;
#endif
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
#ifdef TBT_DASHBOARD
    if (timed)
        telemetry_wait();
    unsigned key = tap(&held, NULL);
    if (timed)
        telemetry_wait_done(pause);
    return key;
#else
    (void)timed;
    (void)pause;
    return tap(&held, NULL);
#endif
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
        if (page == PLAY && key == SELECT)
        {
#ifdef TBT_DASHBOARD
            menu_open(foreground_pixels(DASHBOARD));
            for (unsigned i = 0; i < LAUNCH_FRAMES; ++i)
            {
                menu_launch(i);
                if (!submit())
                    break;
                if (!i)
                    usleep(LAUNCH_FRAMES == 1 ? 360000 : 120000);
            }
            menu_close();
#endif
            return;
        }
        bool ready = true;
        if (page == DETAILS || page == TERMINAL)
        {
            if (key == BACK)
                page = page == DETAILS ? INFO : PLAY;
#ifdef TBT_DASHBOARD
            else if (page == DETAILS && key == SELECT)
            {
                ready = instruments();
                if (session_requested())
                    return;
            }
#endif
            else
                continue;
        }
        else if (key == SELECT)
            page = page == INFO ? DETAILS : TERMINAL;
        else if (key == NEXT || key == PREVIOUS)
        {
            enum page next =
                (page + (key == NEXT ? 1 : CHOICE_COUNT - 1)) % CHOICE_COUNT;
#ifdef TBT_DASHBOARD
            ready = pan(page, next);
#endif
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
