#include "foreground.h"
#include "devices.h"
#include "indexed_frame.h"
#include "irq_timer.h"
#include "rd32_display.h"
#include "rd32_inputs.h"
#include "session.h"
#include "viewer.h"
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
    while (!rd32_panel_idle(rd32_panel_status()))
    {
        if (timer_ticks() - start >= IRQ_TIMER_HZ)
            return false;
        usleep(10000);
    }
    return true;
}

static void acquire(enum foreground next)
{
    // Mask pending presses too. A release and repress lost in a flush
    // remain masked until a confirmed release reaches this consumer.
    blocked = rd32_buttons_flush().held;
    pending = rd32_input_levels() & ~blocked;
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
    if (!foreground_release(NULL) || !rd32_panel_only(rd32_panel_status()) ||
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
    return devices_pixels();
}

void foreground_palette(enum foreground owner, const uint8_t *colors)
{
    require_owner(owner);
    rd32_panel_palette(colors);
}

void foreground_color(enum foreground owner, unsigned index, uint16_t color)
{
    require_owner(owner);
    rd32_panel_color(index, color);
}

static uint64_t last_page;

void foreground_present(enum foreground owner)
{
    require_owner(owner);
    rd32_panel_present(viewer_mirror());
    if (owner == DASHBOARD)
        last_page = timer_ticks();
}

void foreground_try_present(void)
{
    if (rd32_panel_idle(rd32_panel_status()))
        foreground_present(GAME);
}

// The panel retains a static page. Reissue that same page for a late
// viewer and for the client's picture timeout. Finish before editing it.
bool foreground_refresh(void)
{
    require_owner(DASHBOARD);
    if (viewer_connected() && timer_ticks() - last_page >= IRQ_TIMER_HZ / 2)
    {
        if (!wait_idle())
            return false;
        foreground_present(DASHBOARD);
        return wait_idle();
    }
    return true;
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
        pending &= rd32_input_levels() & ~sample->held;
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
