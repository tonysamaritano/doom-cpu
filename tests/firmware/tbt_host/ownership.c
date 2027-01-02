// The actual owner, filter, input queue and packed LCD writes, with local
// registers.
#include "console_peer.h"
#include "foreground.h"
#include "irq_timer.h"
#include "lcd.h"
#include "raven_input.h"
#include "session.h"
#include "viewer.h"
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>

static bool watching;
uint32_t registers[4], pins;
uint8_t doom_framebuffer[64000];

uint8_t *devices_pixels(void)
{
    return doom_framebuffer;
}

uint64_t now, tick_step;
static struct button_stream queue;
static jmp_buf rejected;
static bool busy, testing;

static void verify(bool ok, const char *condition)
{
    if (!ok)
    {
        fprintf(stderr, "Failed %s\n", condition);
        exit(EXIT_FAILURE);
    }
}
#define check(ok) verify((ok), #ok)

void session_fault(void)
{
    check(testing);
    longjmp(rejected, 1);
}

struct button_sample rd32_buttons_flush(void)
{
    return (struct button_sample){now, button_stream_flush(&queue)};
}

enum button_result rd32_buttons_take(struct button_sample *sample)
{
    return button_stream_take(&queue, sample);
}

static void change(uint16_t bits)
{
    pins = bits;
    button_stream_sample(&queue, bits, ++now, 1);
    button_stream_sample(&queue, bits, ++now, 1);
}

static bool drain(void)
{
    return !busy;
}

static void wrong_owner(void)
{
    testing = true;
    struct button_sample sample;
    uint8_t colors[768] = {0};
    if (!setjmp(rejected))
    {
        foreground_palette(GAME, colors);
        verify(false, "wrong-owner palette was accepted");
    }
    if (!setjmp(rejected))
    {
        foreground_present(GAME);
        verify(false, "wrong-owner present was accepted");
    }
    if (!setjmp(rejected))
    {
        foreground_take(GAME, &sample);
        verify(false, "wrong-owner take was accepted");
    }
    if (!setjmp(rejected))
    {
        foreground_pixels(GAME);
        verify(false, "wrong-owner pixels was accepted");
    }
    testing = false;
    puts("Rejected wrong-owner palette, PRESENT, queue and framebuffer");
}

static void transfer(enum foreground next)
{
    change(255);
    for (unsigned i = 0; i < BUTTON_CAPACITY + 4; ++i)
        change(i & 1 ? 255 : 0);
    check(queue.lost);
    check(next == GAME ? foreground_game(drain) : foreground_menu());
    check(!queue.lost && foreground_sync(next).held == 0);
    unsigned remaining = 255;
    for (unsigned bit = 1; bit <= 128; bit <<= 1)
    {
        struct button_sample sample;
        remaining &= ~bit;
        change(remaining);
        check(foreground_take(next, &sample) == BUTTON_CHANGE && !sample.held);
        change(remaining | bit);
        check(foreground_take(next, &sample) == BUTTON_CHANGE &&
              sample.held == bit);
        change(remaining);
        check(foreground_take(next, &sample) == BUTTON_CHANGE && !sample.held);
    }
    change(0);
    check(foreground_sync(next).held == 0);
}

static void pending_press(void)
{
    // BTN0 has only reached the first debounce sample when the game
    // takes over. Neither an immediate sync nor an unrelated edge can
    // treat that unconfirmed low level as a release.
    pins = 1;
    button_stream_sample(&queue, pins, ++now, 1);
    check(foreground_game(drain));
    check(foreground_sync(GAME).held == 0);
    change(1);
    struct button_sample sample;
    check(foreground_take(GAME, &sample) == BUTTON_CHANGE && !sample.held);
    change(0);
    change(1);
    check(foreground_take(GAME, &sample) == BUTTON_CHANGE && !sample.held);
    check(foreground_take(GAME, &sample) == BUTTON_CHANGE && sample.held == 1);
    puts("Press pending at handoff suppressed, next press delivered");
}

static void viewer(void)
{
    struct console_peer p = {0};
    struct stream_controls state = {1, 255, UINT32_MAX / 2};
    uint8_t packet[STREAM_INPUT_SIZE];
    int yaw;
    for (unsigned i = 0; i < 4; ++i)
    {
        if (i == 2)
            state.held = 0;
        if (i == 3)
        {
            state.toggles ^= 1;
            state.yaw += 5;
        }
        stream_encode(packet, 0, i, &state);
        check(peer_receive(&p, packet, sizeof(packet)));
        check(!peer_receive(&p, packet, sizeof(packet)));
        check(peer_sample(&p, &yaw) == (i == 3));
        check(yaw == (i == 3 ? 5 : 0));
        check(!peer_sample(&p, &yaw) && !yaw);
    }
    state.held = 1;
    state.yaw += 400;
    state.toggles ^= 1;
    stream_encode(packet, 0, 4, &state);
    check(peer_receive(&p, packet, sizeof(packet)));
    peer_baseline(&p);
    check(!peer_receive(&p, packet, sizeof(packet)));
    check(!peer_sample(&p, &yaw) && !yaw);
    stream_encode(packet, 0, 5, &state);
    check(peer_receive(&p, packet, sizeof(packet)));
    check(!peer_sample(&p, &yaw) && !yaw);
}

// Drive actual INP1 reports through the peer and Heretic edge mask.
static void reload(uint32_t held, uint32_t expected)
{
    struct console_peer p = {0};
    struct stream_controls state = {0};
    uint8_t packet[STREAM_INPUT_SIZE];
    int yaw;
    uint32_t toggles = (1u << STREAM_MENU) | (1u << STREAM_PAUSE);
    stream_encode(packet, 0, 1, &state);
    check(peer_receive(&p, packet, sizeof(packet)));
    state.held = state.toggles = held | toggles;
    stream_encode(packet, 0, 2, &state);
    check(peer_receive(&p, packet, sizeof(packet)));
    uint32_t delivered = raven_keys(peer_sample(&p, &yaw), false);
    check(delivered == (expected | toggles));
    peer_rebase(&p, raven_movement());
    delivered = raven_after_load(delivered);
    check(!peer_receive(&p, packet, sizeof(packet)));
    stream_encode(packet, 0, 3, &state);
    check(peer_receive(&p, packet, sizeof(packet)));
    uint32_t keys = raven_keys(peer_sample(&p, &yaw), false);
    check(keys == expected && !(delivered & keys));
    state.held = 0;
    stream_encode(packet, 0, 4, &state);
    check(peer_receive(&p, packet, sizeof(packet)));
    check(!peer_sample(&p, &yaw));
    state.held = held | toggles;
    state.toggles = 0;
    stream_encode(packet, 0, 5, &state);
    check(peer_receive(&p, packet, sizeof(packet)));
    check(raven_keys(peer_sample(&p, &yaw), false) == (expected | toggles));
}

int main(void)
{
    registers[LCD_STATUS] = LCD_IDLE;
    check(!foreground_menu());
    registers[LCD_STATUS] = LCD_IDLE | LCD_HAS_PANEL_ONLY;
    check(foreground_menu());
    wrong_owner();
    tick_step = IRQ_TIMER_HZ;
    registers[LCD_STATUS] = LCD_HAS_PANEL_ONLY;
    uint64_t start = now;
    check(!foreground_game(drain));
    check(now - start == 2 * IRQ_TIMER_HZ);
    check(foreground_pixels(DASHBOARD) == doom_framebuffer);
    registers[LCD_STATUS] |= LCD_IDLE;
    transfer(GAME);
    registers[LCD_STATUS] = LCD_HAS_PANEL_ONLY;
    check(!foreground_release(NULL));
    check(foreground_pixels(GAME) == doom_framebuffer);
    registers[LCD_STATUS] |= LCD_IDLE;
    tick_step = 0;
    busy = true;
    check(!foreground_menu());
    foreground_color(GAME, 42, 11);
    check(registers[LCD_PALETTE] == (42 << 16 | 11));
    busy = false;
    transfer(DASHBOARD);
    check(queue.resyncs == 2);
    foreground_present(DASHBOARD);
    check(registers[LCD_PRESENT] == LCD_PRESENT_PANEL_ONLY);
    now += IRQ_TIMER_HZ;
    check(foreground_refresh() &&
          registers[LCD_PRESENT] == LCD_PRESENT_PANEL_ONLY);
    watching = true;
    check(foreground_refresh() && registers[LCD_PRESENT] == 0);
    registers[LCD_PRESENT] = LCD_PRESENT_PANEL_ONLY;
    check(foreground_refresh() &&
          registers[LCD_PRESENT] == LCD_PRESENT_PANEL_ONLY);
    now += IRQ_TIMER_HZ / 2;
    check(foreground_refresh() && registers[LCD_PRESENT] == 0);
    change(1);
    pins = 0; // Raw release has not yet reached the debouncer.
    check(foreground_game(drain));
    check(foreground_sync(GAME).held == 0);
    foreground_present(GAME);
    check(registers[LCD_PRESENT] == 0);
    check(foreground_release(NULL));
    wrong_owner();
    check(foreground_menu());
    change(0);
    pending_press();
    viewer();
    reload(1u << STREAM_FORWARD, 1u << STREAM_FORWARD);
    reload((1u << STREAM_BACKSPACE) | (1u << STREAM_FORWARD),
           1u << STREAM_KEY_COUNT);
    reload((1u << STREAM_BACKSPACE) | (1u << STREAM_STRAFE_LEFT),
           1u << (STREAM_KEY_COUNT + 2));
    puts("Drain failure, all eight levels both ways, overflow and viewer "
         "baseline passed");
}

bool viewer_connected(void)
{
    return watching;
}

bool viewer_mirror(void)
{
    return watching;
}
