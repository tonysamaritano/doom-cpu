#include "menu.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static _Alignas(4) uint8_t frame[FRAME_SIZE];

static void prepare(void)
{
#ifdef TBT_DASHBOARD
    // Every dashboard page paints the full screen. The host check
    // reserves index 255 to detect gaps, even between similar frames.
    memset(frame, 255, sizeof(frame));
#endif
}

static void emit(void)
{
    if (fwrite(frame, 1, sizeof(frame), stdout) != sizeof(frame))
        exit(EXIT_FAILURE);
    prepare();
}

int main(int argc, char **argv)
{
    prepare();
    menu_open(frame);
    for (unsigned i = 0; i < 256; i++)
    {
        uint16_t color = menu_color(i);
        putchar(color & 255);
        putchar(color >> 8);
    }
#ifdef TBT_DASHBOARD
    if (argc == 2 && !strcmp(argv[1], "--cold"))
    {
        for (unsigned n = 0; n <= LOAD_CELLS; ++n)
        {
            menu_splash(n);
            emit();
        }
        menu_bad_data();
        emit();
        menu_close();
        return fflush(stdout) || ferror(stdout) ? EXIT_FAILURE : EXIT_SUCCESS;
    }
#else
    (void)argv;
#endif
    if (argc != 1)
        return EXIT_FAILURE;
    for (enum page i = PLAY; i <= QUIT_GAME; ++i)
    {
        menu_draw(i);
        emit();
    }
#ifdef TBT_DASHBOARD
    menu_draw(RESET_NEEDED);
    emit();
    menu_launch(0);
    emit();
    for (unsigned n = 0; n <= LOAD_CELLS; n += 5)
    {
        menu_splash(n);
        emit();
    }
    for (enum page from = PLAY; from < CHOICE_COUNT; ++from)
        for (enum page to = PLAY; to < CHOICE_COUNT; ++to)
            if (to != from)
                for (unsigned step = 1; step < PAN_STEPS; ++step)
                {
                    menu_pan(from, to, step);
                    emit();
                }
    for (unsigned i = 1; i < LAUNCH_FRAMES; ++i)
    {
        menu_launch(i);
        emit();
    }
#endif
    menu_close();
    return fflush(stdout) || ferror(stdout) ? EXIT_FAILURE : EXIT_SUCCESS;
}
