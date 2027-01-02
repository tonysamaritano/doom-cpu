// Simulation only. Launch the preloaded IWAD in three fresh tasks.
// The first saves, the second restores, the third drives level transitions.
#include "console_input.h"
#include "doomdef.h"
#include "keyboard.h"
#include "launcher.h"
#include "protocol.h"
#include "session.h"
#include "volume.h"
#include <stdio.h>
#include <stdlib.h>
extern uint8_t __iwad_start[];
static int start, step;
void __real_launcher_wait(bool bypass);
void __wrap_launcher_wait(bool bypass)
{
    if (start++ >= 3)
        return __real_launcher_wait(bypass);
    struct release game = edition_info(HERETIC);
    if (!session_claim(LIBRARY) || !session_publish((struct game_image){
                                       __iwad_start, game.size, game.name}))
        abort();
    puts("TEST HERETIC");
}
int __real_volume_save(const char *, bool, const uint8_t *, size_t);
int __wrap_volume_save(const char *path, bool replace, const uint8_t *data,
                       size_t n)
{
    int rc = __real_volume_save(path, replace, data, n);
    uint8_t corrupt[100];
    if (rc || n < 100)
        return -1;
    memcpy(corrupt, data, sizeof corrupt);
    corrupt[0] ^= 1;
    rc = __real_volume_save(SD_SAVES "/HRT_1B.SAV", false, corrupt,
                            sizeof corrupt);
    if (!rc)
        puts("HERETIC DAMAGED PARTNER");
    return rc;
}
extern player_t heretic_players[];
extern int heretic_gameaction, heretic_paused, heretic_MenuActive;
extern ticcmd_t heretic_commands[];
bool __real_console_command(struct console_input *, uint16_t *);
bool __wrap_console_command(struct console_input *input, uint16_t *held)
{
    bool ok = __real_console_command(input, held);
    if (ok && start == 3 && step >= 2 && step < 5)
        *held |= 1 << STREAM_FORWARD;
    return ok;
}
extern uint32_t __real_remote_command(uint32_t now, int *yaw);
uint32_t __wrap_remote_command(uint32_t now, int *yaw)
{
    static bool reported;
    if (start == 2 && !reported && heretic_players[0].message &&
        !strcmp(heretic_players[0].message, "SD SAVE RECOVERED"))
    {
        puts("RECOVERY MESSAGE OK");
        reported = true;
    }
    if (start != 3)
        return __real_remote_command(now, yaw);
    *yaw = 0;
    unsigned n = step++;
    int move = heretic_commands[0].forwardmove;
    // Observe the previous command before injecting the next one.
    // Reload once with the board button and once with the viewer held.
    if (n == 3 || n == 7)
        heretic_gameaction = ga_loadlevel;
    if (n == 5 && move > 0)
        puts("LOCAL REPLAY OK");
    if (n == 6 || n == 10)
    {
        if (!move && !heretic_paused && !heretic_MenuActive)
            puts("RELEASE OK");
    }
    if (n == 6)
        viewer_keyboard_report(1u << STREAM_FORWARD, 0);
    if (n == 9)
    {
        if (move > 0)
            puts("VIEWER REPLAY OK");
        viewer_keyboard_release();
    }
    // Pitch up, then center without firing.
    if (n == 11 || n == 12)
        return (1u << STREAM_BACKSPACE) | (1u << STREAM_STRAFE_LEFT);
    if (n == 13 && heretic_players[0].lookdir)
    {
        puts("PITCH OK");
        return (1u << STREAM_BACKSPACE) | (1u << STREAM_USE);
    }
    if (n == 14 && !(heretic_commands[0].buttons & BT_ATTACK) &&
        !heretic_players[0].lookdir)
        puts("CENTER OK");
    // A held chord must never turn into ordinary movement.
    if (n == 15 || n == 19)
    {
        viewer_keyboard_report(
            (1u << STREAM_BACKSPACE) |
                (1u << (n == 15 ? STREAM_FORWARD : STREAM_STRAFE_LEFT)),
            0);
        heretic_gameaction = ga_loadlevel;
    }
    if (n == 17 || n == 21)
    {
        unsigned action = heretic_commands[0].lookfly;
        if (!move && !heretic_commands[0].sidemove &&
            (n == 17 ? (action >> 4) == 5 : (action & 15) != 0))
            puts("CHORD REPLAY OK");
        viewer_keyboard_release();
    }
    if (n == 22)
        puts("TEST FINISHED");
    return keyboard_sample(true);
}
