#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "game.h"

// The shell launches the real entry point. Stand in for the renderer so
// the ROM upload and task lifetime checks need no game data.
static pid_t player;
static unsigned starts, releases, foreign;
static bool playing;
static enum
{
    NORMAL,
    EXPLICIT_EXIT,
    FAILED_RETURN
} outcome;

int doom_run(void)
{
    ++starts;
    player = getpid();
    puts("Starting");
    usleep(120000);
    playing = true;
    puts("Playing");
    usleep(120000);
    if (outcome == EXPLICIT_EXIT)
        exit(EXIT_FAILURE);
    if (outcome == FAILED_RETURN)
    {
        puts("Returning failure");
        return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
}

bool doom_release(void)
{
    if (!player || player != getpid())
        ++foreign;
    ++releases;
    player = 0;
    return true;
}

// Select a failure before launch. After launch, observe only.
struct nsh_vtbl_s;
int __wrap_cmd_uptime(struct nsh_vtbl_s *vtbl, int argc, char **argv)
{
    (void)vtbl;
    if (!starts)
        outcome = argc == 2 && !strcmp(argv[1], "return") ? FAILED_RETURN
                                                          : EXPLICIT_EXIT;
    dprintf(1, "started=%u playing=%d owner=%d releases=%u foreign=%u\n",
            starts, playing, (int)player, releases, foreign);
    return 0;
}
