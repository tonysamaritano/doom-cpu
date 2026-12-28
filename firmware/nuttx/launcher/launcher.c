#include "launcher.h"
#include "buttons.h"
#include "irq_timer.h"
#include "lcd.h"
#include "menu.h"
#include "supervisor.h"
#include <stdio.h>
#include <unistd.h>

// Bit positions at the console input register, in physical button order.
enum
{
    SELECT = 1 << 0,
    BACK = 1 << 2,
    NEXT = 1 << 6,
    PREVIOUS = 1 << 5
};
enum
{
    KEYS = SELECT | BACK | NEXT | PREVIOUS
};

static bool wait_idle(void)
{
    uint64_t start = timer_ticks();
    while (!(lcd[LCD_STATUS] & LCD_IDLE))
    {
        if (timer_ticks() - start >= IRQ_TIMER_HZ)
            return false;
        usleep(10000);
    }
    return true;
}

// A complete tap belongs to the launcher. A key held at entry, a chord
// or a lost transition must not confirm a launch or fire in the game.
static unsigned tap(unsigned *held)
{
    unsigned candidate = 0;
    for (;;)
    {
        if (session_requested())
            return 0;
        struct button_sample sample;
        enum button_result result = rd32_buttons_take(&sample);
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
    if (!(lcd[LCD_STATUS] & LCD_HAS_PANEL_ONLY) || !wait_idle())
        return false;
    menu_open((uint8_t *)(uintptr_t)GRAPHICS_BASE);
    menu_draw(page);
    menu_close();
    lcd[LCD_PRESENT] = LCD_PRESENT_PANEL_ONLY;
    if (!wait_idle())
        return false;
    printf("TBT %u\n", (unsigned)page);
    return true;
}

static bool display(enum page page)
{
    if (!(lcd[LCD_STATUS] & LCD_HAS_PANEL_ONLY) || !wait_idle())
        return false;
    for (unsigned i = 0; i < 256; ++i)
        lcd_set_color(i, menu_color(i));
    held = rd32_buttons_flush().held & KEYS;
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
