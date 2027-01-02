// Test-only second lower half on the simulated storage guest.
#include "console_remote.h"
#include "keyboard.h"
#include "protocol.h"
#include "volume.h"
#include <fcntl.h>
#include <nuttx/config.h>
#include <nuttx/input/keyboard.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static struct keyboard_lowerhalf_s second;
static unsigned game, tic;

static void require(bool passed)
{
    if (!passed)
    {
        puts("Keyboard fixture failed");
        exit(EXIT_FAILURE);
    }
}

static void check_keyboard(void)
{
    char *args[] = {"/dev/testkbd", NULL};
    require(keyboard_register(&second, args[0], 48) == 0);
    require(task_create("keys", CONFIG_SYSTEM_NSH_PRIORITY + 2, 4096,
                        keyboard_listen, args) > 0);

    uint32_t all = (1u << STREAM_KEY_COUNT) - 1;
    int observer = open("/dev/kbd0", O_RDONLY | O_NONBLOCK);
    require(observer >= 0);
    // Leave both the game and an independent reader idle for more
    // transitions than fit in the upper half. Only the observer can
    // overflow. The service drains a complete report every time.
    for (unsigned i = 0; i < 8; ++i)
        viewer_keyboard_report(0, all);
    require(keyboard_sample(true) == all && !keyboard_sample(true));
    struct keyboard_event_s report[2 * STREAM_KEY_COUNT];
    require(read(observer, report, sizeof(report)) == sizeof(report));
    require(report[STREAM_FIRE].type == KEYBOARD_PRESS &&
            report[STREAM_FIRE].code == ' ');
    require(report[STREAM_PAUSE].type == KEYBOARD_SPECPRESS &&
            report[STREAM_PAUSE].code == KEYCODE_PAUSE);
    close(observer);
    viewer_keyboard_report(1, 1);
    require(keyboard_sample(true) == 1);
    viewer_keyboard_release();
    require(!keyboard_sample(true));
    viewer_keyboard_report(1, 0);
    require(keyboard_sample(true) == 1);
    // A viewer holding Fire must not mask Use on a second keyboard.
    keyboard_event(&second, 'e', KEYBOARD_PRESS);
    require(keyboard_sample(true) == (1 | (1u << STREAM_USE)));
    keyboard_event(&second, 'e', KEYBOARD_RELEASE);
    require(keyboard_sample(true) == 1);
    keyboard_event(&second, ' ', KEYBOARD_PRESS);
    require(keyboard_sample(true) == 1);
    viewer_keyboard_release();
    require(keyboard_sample(false) == 1);
    keyboard_event(&second, ' ', KEYBOARD_RELEASE);
    require(!keyboard_sample(false));

    keyboard_event(&second, KEYCODE_UP, KEYBOARD_SPECPRESS);
    remote_resume();
    require(!keyboard_sample(false));
    keyboard_event(&second, KEYCODE_UP, KEYBOARD_SPECREL);
    keyboard_event(&second, KEYCODE_UP, KEYBOARD_SPECPRESS);
    keyboard_event(&second, KEYCODE_UP, KEYBOARD_SPECREL);
    require(keyboard_sample(false) == 1u << STREAM_FORWARD);
    require(!keyboard_sample(false));
    // Keep movement across a level load, but suppress toggles and
    // never undo a focus change until that key has been released.
    uint32_t forward = 1u << STREAM_FORWARD;
    uint32_t toggles = (1u << STREAM_MENU) | (1u << STREAM_PAUSE);
    viewer_keyboard_report(forward | toggles, 0);
    remote_rebase(forward);
    require(keyboard_sample(true) == forward);
    viewer_keyboard_release();
    require(!keyboard_sample(true));
    keyboard_event(&second, KEYCODE_UP, KEYBOARD_SPECPRESS);
    keyboard_event(&second, 27, KEYBOARD_PRESS);
    remote_rebase(forward);
    require(keyboard_sample(false) == forward);
    remote_resume();
    remote_rebase(forward);
    require(!keyboard_sample(false));
    keyboard_event(&second, KEYCODE_UP, KEYBOARD_SPECREL);
    keyboard_event(&second, 27, KEYBOARD_RELEASE);
    require(!keyboard_sample(false));
    puts("Keyboard events OK");
}

// The next task must reach the intact save from the keyboard-driven menu
// even with a truncated partner claiming the same generation.
int __real_volume_save(const char *, bool, const uint8_t *, size_t);
int __wrap_volume_save(const char *path, bool replace, const uint8_t *data,
                       size_t size)
{
    int rc = __real_volume_save(path, replace, data, size);
    if (rc)
        return rc;
    uint8_t damaged[100];
    require(size >= sizeof(damaged) && !strcmp(path, SD_SAVES "/SHR_1A.SAV"));
    memcpy(damaged, data, sizeof(damaged));
    damaged[0] ^= 1;
    require(!__real_volume_save(SD_SAVES "/SHR_1B.SAV", false, damaged,
                                sizeof(damaged)));
    puts("Damaged partner installed");
    return 0;
}

int __real_doom_run(void);

int __wrap_doom_run(void)
{
    if (++game == 1)
        check_keyboard();
    tic = 0;
    return __real_doom_run();
}

uint32_t __real_remote_command(uint32_t now, int *yaw);

uint32_t __wrap_remote_command(uint32_t now, int *yaw)
{
    // Drive the actual menu with taps from the second keyboard alone.
    ++tic;
    if (tic == 5)
    {
        keyboard_event(&second, 27, KEYBOARD_PRESS);
        keyboard_event(&second, 27, KEYBOARD_RELEASE);
    }
    if (tic == 7 || tic == 9 || (game == 1 && tic == 11))
    {
        keyboard_event(&second, KEYCODE_DOWN, KEYBOARD_SPECPRESS);
        keyboard_event(&second, KEYCODE_DOWN, KEYBOARD_SPECREL);
    }
    if (tic == 13 || tic == 15 || (game == 1 && tic == 17))
    {
        keyboard_event(&second, '\n', KEYBOARD_PRESS);
        keyboard_event(&second, '\n', KEYBOARD_RELEASE);
    }
    return __real_remote_command(now, yaw);
}
