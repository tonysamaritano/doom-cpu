#include "menu.h"
#include <stdio.h>
#include <stdlib.h>

int main(void)
{
    static _Alignas(4) uint8_t frame[FRAME_SIZE];
    menu_open(frame);
    for (unsigned i = 0; i < 256; i++)
    {
        uint16_t color = menu_color(i);
        putchar(color & 255);
        putchar(color >> 8);
    }
    for (enum page i = PLAY; i <= QUIT_GAME; ++i)
    {
        menu_draw(i);
        if (fwrite(frame, 1, sizeof(frame), stdout) != sizeof(frame))
            return EXIT_FAILURE;
    }
    menu_close();
    return fflush(stdout) ? EXIT_FAILURE : EXIT_SUCCESS;
}
