#include "menu.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static _Alignas(4) uint8_t frame[FRAME_SIZE];
static const char *const names[] = {
    [PLAY] = "play",       [INFO] = "info",         [SHELL] = "shell",
    [DETAILS] = "details", [TERMINAL] = "terminal", [RESUME] = "resume",
    [QUIT_GAME] = "quit",  [RESET_NEEDED] = "reset"};

static void prepare(void)
{
#ifdef TBT_DASHBOARD
    // Index 255 must never survive a complete dashboard repaint.
    memset(frame, 255, sizeof(frame));
#endif
}

// An ASCII name line precedes each fixed-size frame. Consumers can pick
// frames by name without knowing how many animations a renderer supports.
static void emit(void)
{
    if (fwrite(frame, 1, sizeof(frame), stdout) != sizeof(frame))
        exit(EXIT_FAILURE);
    prepare();
}

int main(void)
{
    prepare();
    menu_open(frame);
    puts(TBT_UI);
    for (unsigned i = 0; i < 256; i++)
    {
        uint16_t color = menu_color(i);
        putchar(color & 255);
        putchar(color >> 8);
    }
    for (enum page i = PLAY; i <= QUIT_GAME; ++i)
    {
        menu_draw(i);
        puts(names[i]);
        emit();
    }
#ifdef TBT_DASHBOARD
    menu_draw(RESET_NEEDED);
    puts(names[RESET_NEEDED]);
    emit();
    for (unsigned n = 0; n <= LOAD_CELLS; ++n)
    {
        menu_splash(n);
        printf("boot.%02u\n", n);
        emit();
    }
    menu_bad_data();
    puts("bad-data");
    emit();
    for (enum page from = PLAY; from < CHOICE_COUNT; ++from)
        for (enum page to = PLAY; to < CHOICE_COUNT; ++to)
            if (to != from)
                for (unsigned step = 1; step < PAN_STEPS; ++step)
                {
                    menu_pan(from, to, step);
                    printf("pan.%s.%s.%02u\n", names[from], names[to], step);
                    emit();
                }
    for (unsigned i = 0; i < LAUNCH_FRAMES; ++i)
    {
        menu_launch(i);
        printf("hangar.%02u\n", i);
        emit();
    }
#endif
    menu_close();
    return fflush(stdout) || ferror(stdout) ? EXIT_FAILURE : EXIT_SUCCESS;
}
