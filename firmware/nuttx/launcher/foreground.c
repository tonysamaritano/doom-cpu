#include "foreground.h"
#include "indexed_frame.h"
#include "irq_timer.h"
#include "lcd.h"
#include "supervisor.h"
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static enum foreground active;
static uint16_t blocked, pending;
static bool (*drain_game)(void);

static void require_owner(enum foreground owner)
{
    if (active != owner)
        session_fault();
}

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

static uint16_t raw_pins(void)
{
    return *(volatile const uint32_t *)(uintptr_t)INPUTS_BASE;
}

static void acquire(enum foreground next)
{
    // Mask pending presses too. A release and repress lost in a flush
    // remain masked until a confirmed release reaches this consumer.
    blocked = rd32_buttons_flush().held;
    pending = raw_pins() & ~blocked;
    active = next;
}

bool foreground_game(bool (*drain)(void))
{
    if (active == GAME || !drain)
        session_fault();
    if (!wait_idle())
    {
        puts("Display busy. Cannot start game.");
        return false;
    }
    drain_game = drain;
    acquire(GAME);
    return true;
}

bool foreground_release(uint8_t *frame)
{
    if (frame)
        require_owner(GAME);
    // Also used after a kill. The deferred code is still valid until
    // release succeeds, and a suspended game has already drained.
    if (active != GAME)
        return true;
    if (!drain_game() || !wait_idle())
        return false;
    if (frame)
        memcpy(frame, foreground_pixels(GAME), FRAME_SIZE);
    active = 0;
    return true;
}

bool foreground_menu(void)
{
    if (!foreground_release(NULL) || !(lcd[LCD_STATUS] & LCD_HAS_PANEL_ONLY) ||
        !wait_idle())
        return false;
    acquire(DASHBOARD);
    return true;
}

bool foreground_idle(enum foreground owner)
{
    require_owner(owner);
    return wait_idle();
}

uint8_t *foreground_pixels(enum foreground owner)
{
    require_owner(owner);
    return (uint8_t *)(uintptr_t)GRAPHICS_BASE;
}

void foreground_palette(enum foreground owner, const uint8_t *colors)
{
    require_owner(owner);
    lcd_set_palette(colors);
}

void foreground_color(enum foreground owner, unsigned index, uint16_t color)
{
    require_owner(owner);
    lcd_set_color(index, color);
}

void foreground_present(enum foreground owner, bool mirror)
{
    require_owner(owner);
    lcd[LCD_PRESENT] = mirror ? 0 : LCD_PRESENT_PANEL_ONLY;
}

// Each bit must be observed up at least once after a transfer. Flushes
// within a game (including level loads) retain ordinary movement keys.
static void filter(struct button_sample *sample)
{
    // A flush before debounce confirmation is not a release. Once
    // confirmed, use queued levels alone so quick re-presses survive.
    if (pending)
    {
        blocked |= pending & sample->held;
        pending &= raw_pins() & ~sample->held;
    }
    blocked &= sample->held;
    sample->held &= ~blocked;
}

enum button_result foreground_take(enum foreground owner,
                                   struct button_sample *sample)
{
    require_owner(owner);
    enum button_result result = rd32_buttons_take(sample);
    if (result != BUTTON_EMPTY)
        filter(sample);
    return result;
}

struct button_sample foreground_sync(enum foreground owner)
{
    require_owner(owner);
    struct button_sample sample = rd32_buttons_flush();
    filter(&sample);
    return sample;
}
