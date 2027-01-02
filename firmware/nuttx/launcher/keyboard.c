#include "keyboard.h"
#include "protocol.h"
#include <errno.h>
#include <fcntl.h>
#include <nuttx/fs/fs.h>
#include <nuttx/input/keyboard.h>
#include <sched.h>

#define VIEWER_KEYBOARD "/dev/kbd0"
#define SPECIAL(code) (0x100u | KEYCODE_##code)

// INP1 sends logical keys. Present a single canonical keyboard layout
// independent of the client (browser, gamepad, touch or native keyboard).
// ASCII and special key codes occupy different namespaces in NuttX.
static const uint16_t layout[STREAM_KEY_COUNT] = {
    [STREAM_FIRE] = ' ',
    [STREAM_USE] = 'e',
    [STREAM_FORWARD] = SPECIAL(UP),
    [STREAM_BACK] = SPECIAL(DOWN),
    [STREAM_LEFT] = SPECIAL(LEFT),
    [STREAM_RIGHT] = SPECIAL(RIGHT),
    [STREAM_MENU] = 27,
    [STREAM_MAP] = '\t',
    [STREAM_PAUSE] = SPECIAL(PAUSE),
    [STREAM_STRAFE_LEFT] = 'a',
    [STREAM_STRAFE_RIGHT] = 'd',
    [STREAM_RUN] = SPECIAL(LSHIFT),
    [STREAM_STRAFE] = SPECIAL(LALT),
    [STREAM_ENTER] = '\n',
    [STREAM_BACKSPACE] = 127,
    [STREAM_YES] = 'y',
    [STREAM_NO] = 'n',
    [STREAM_WEAPON1] = '1',
    [STREAM_WEAPON2] = '2',
    [STREAM_WEAPON3] = '3',
    [STREAM_WEAPON4] = '4',
    [STREAM_WEAPON5] = '5',
    [STREAM_WEAPON6] = '6',
    [STREAM_WEAPON7] = '7',
};

struct keyboard
{
    struct file file;
    uint32_t held, taps, blocked;
};

static struct keyboard_lowerhalf_s viewer;
static struct keyboard keys, local;
static uint32_t previous;

// Any keyboard in event mode can supply this reader. Drain a complete
// report before publishing it, retaining taps that ended between tics.
static bool drain(struct keyboard *device)
{
    struct keyboard_event_s events[2 * STREAM_KEY_COUNT];
    ssize_t n = file_read(&device->file, events, sizeof(events));
    while (n == -EINTR)
        n = file_read(&device->file, events, sizeof(events));
    if (n <= 0 || n % sizeof(events[0]))
        return false;

    // A full external queue may have lost a release. Reconstruct from
    // only the retained events. The viewer drains every report, whose
    // maximum is exactly one press and one release per logical key.
    uint32_t held = n == sizeof(events) ? 0 : device->held;
    uint32_t released = 0, taps = 0;
    for (unsigned i = 0; i < (unsigned)n / sizeof(events[0]); ++i)
    {
        uint32_t type = events[i].type;
        uint32_t code = events[i].code;
        if (code > 255)
            continue;
        if (type == KEYBOARD_SPECPRESS || type == KEYBOARD_SPECREL)
        {
            if (code == KEYCODE_RSHIFT)
                code = KEYCODE_LSHIFT;
            if (code == KEYCODE_RALT)
                code = KEYCODE_LALT;
            code |= 0x100;
        }
        else if (type != KEYBOARD_PRESS && type != KEYBOARD_RELEASE)
            continue;
        else if (code >= 'A' && code <= 'Z')
            code += 'a' - 'A';

        for (unsigned j = 0; j < STREAM_KEY_COUNT; ++j)
        {
            if (layout[j] != code)
                continue;
            uint32_t bit = 1u << j;
            if (type == KEYBOARD_PRESS || type == KEYBOARD_SPECPRESS)
            {
                taps |= bit & ~held;
                held |= bit;
            }
            else
            {
                held &= ~bit;
                released |= bit;
            }
            break;
        }
    }
    sched_lock();
    device->held = held;
    device->blocked &= ~released;
    device->taps |= taps & ~device->blocked;
    sched_unlock();
    return true;
}

int keyboard_listen(int argc, char **argv)
{
    if (argc != 2 || file_open(&local.file, argv[1], O_RDONLY) < 0)
        return 1;
    while (drain(&local))
        ;
    sched_lock();
    local.held = local.taps = local.blocked = 0;
    sched_unlock();
    file_close(&local.file);
    return 0;
}

bool viewer_keyboard_start(void)
{
    if (keyboard_register(&viewer, VIEWER_KEYBOARD, 2 * STREAM_KEY_COUNT) < 0)
        return false;
    if (file_open(&keys.file, VIEWER_KEYBOARD, O_RDONLY | O_NONBLOCK) < 0)
    {
        keyboard_unregister(&viewer, VIEWER_KEYBOARD);
        return false;
    }
    return true;
}

static void emit(uint32_t mask, bool down)
{
    while (mask)
    {
        uint16_t code = layout[__builtin_ctz(mask)];
        uint32_t type = code > 255
                            ? (down ? KEYBOARD_SPECPRESS : KEYBOARD_SPECREL)
                            : (down ? KEYBOARD_PRESS : KEYBOARD_RELEASE);
        keyboard_event(&viewer, code & 255, type);
        mask &= mask - 1;
    }
}

void viewer_keyboard_report(uint32_t held, uint32_t taps)
{
    uint32_t pressed = (held | taps) & ~previous;
    uint32_t released = (previous | taps) & ~held;
    if (pressed || released)
    {
        emit(pressed, true);
        emit(released, false);
        if (drain(&keys))
            previous = held;
        else
        {
            // Fail neutral. A fresh full-state report will restore keys.
            previous = 0;
            sched_lock();
            keys.held = keys.taps = keys.blocked = 0;
            sched_unlock();
        }
    }
}

void keyboard_baseline(uint32_t preserve)
{
    keys.blocked |= keys.held & ~preserve;
    local.blocked |= local.held & ~preserve;
    keys.taps = local.taps = 0;
}

void viewer_keyboard_release(void)
{
    viewer_keyboard_report(0, 0);
    sched_lock();
    keys.held = keys.taps = keys.blocked = 0;
    sched_unlock();
}

static uint32_t sample(struct keyboard *device)
{
    uint32_t state = (device->held | device->taps) & ~device->blocked;
    device->taps = 0;
    return state;
}

uint32_t keyboard_sample(bool viewer_live)
{
    uint32_t state = sample(&local);
    return state | (viewer_live ? sample(&keys) : 0);
}
