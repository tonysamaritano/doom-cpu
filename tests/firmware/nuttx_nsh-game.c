#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#include "game.h"

// The shell launches the real entry point. Stand in for the renderer so
// the ROM upload and task lifetime checks need no game data.
static pid_t player;
static unsigned starts, releases, foreign;
static bool fail, playing;

int doom_run(void)
{
    ++starts;
    player = getpid();
    puts("Starting");
    usleep(120000);
    playing = true;
    puts("Playing");
    usleep(120000);
    if (fail)
        exit(EXIT_FAILURE);
    return EXIT_SUCCESS;
}

void doom_release(void)
{
    if (!player || player != getpid())
        ++foreign;
    ++releases;
    player = 0;
}

// Before launch, arm the explicit exit case. After launch, observe only.
struct nsh_vtbl_s;
int __wrap_cmd_uptime(struct nsh_vtbl_s *vtbl, int argc, char **argv)
{
    (void)vtbl;
    (void)argc;
    (void)argv;
    if (!starts)
        fail = true;
    dprintf(1, "started=%u playing=%d owner=%d releases=%u foreign=%u\n",
            starts, playing, (int)player, releases, foreign);
    return 0;
}
