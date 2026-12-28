#include "launcher.h"
#include "buttons.h"
#include "irq_timer.h"
#include "lcd.h"
#include "menu.h"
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

bool launcher_play(void)
{
    if (!(lcd[LCD_STATUS] & LCD_HAS_PANEL_ONLY) || !wait_idle())
        return false;

    for (unsigned i = 0; i < 256; ++i)
        lcd_set_color(i, menu_color(i));
    menu_open((uint8_t *)(uintptr_t)GRAPHICS_BASE);
    enum page page = PLAY;
    unsigned held = rd32_buttons_flush().held & KEYS;
    bool play = false;
    for (;;)
    {
        menu_draw(page);
        lcd[LCD_PRESENT] = LCD_PRESENT_PANEL_ONLY;
        if (!wait_idle() || page == TERMINAL)
            break;
        printf("TBT %u\n", (unsigned)page);
        unsigned key = tap(&held);
        if (page == DETAILS)
        {
            if (key == BACK)
                page = INFO;
        }
        else if (key == SELECT)
        {
            if (page == PLAY)
            {
                play = true;
                break;
            }
            page = page == INFO ? DETAILS : TERMINAL;
        }
        else if (key == NEXT || key == PREVIOUS)
            page = (page + (key == NEXT ? 1 : CHOICE_COUNT - 1)) % CHOICE_COUNT;
    }
    menu_close();
    return play;
}
