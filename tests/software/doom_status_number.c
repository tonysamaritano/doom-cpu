// Compare status bar numbers with a copy that is redrawn on every frame.
#include "doomtype.h"
#include "i_swap.h"
#include "i_system.h"
#include "st_lib.h"
#include "st_stuff.h"
#include "v_video.h"
#include "w_wad.h"

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum
{
    WIDTH = 320,
    HEIGHT = 200,
    BLANK = 1994, // Doom's value for a weapon without ammunition.
};

boolean automapactive;
boolean inhelpscreens;
byte *st_backing_screen;
static byte screens[2][WIDTH * HEIGHT];
static byte *screen;
static unsigned draws;
static patch_t glyphs[11];

void I_Error(char *format, ...)
{
    va_list args;
    va_start(args, format);
    vfprintf(stderr, format, args);
    va_end(args);
    fputc('\n', stderr);
    exit(EXIT_FAILURE);
}

void *W_CacheLumpName(char *name, int tag)
{
    (void)name;
    (void)tag;
    return &glyphs[10];
}

static void fill(int x, int y, int width, int height, int value)
{
    if (x < 0 || y < 0 || x + width > WIDTH || y + height > HEIGHT)
        I_Error("Draw outside the screen at (%d, %d)", x, y);
    for (int row = y; row < y + height; ++row)
        memset(screen + row * WIDTH + x, value, width);
    ++draws;
}

void V_CopyRect(int srcx, int srcy, byte *source, int width, int height,
                int destx, int desty)
{
    (void)srcx;
    (void)srcy;
    (void)source;
    fill(destx, desty, width, height, 0);
}

void V_DrawPatch(int x, int y, patch_t *patch)
{
    fill(x, y, SHORT(patch->width), SHORT(patch->height),
         1 + (int)(patch - glyphs));
}

int main(void)
{
    patch_t *digits[10];
    for (int i = 0; i < 11; ++i)
    {
        glyphs[i].width = SHORT(8);
        glyphs[i].height = SHORT(16);
        if (i < 10)
            digits[i] = &glyphs[i];
    }
    STlib_init();

    static const int edges[] = {0, 1, 9, 10, 100, 999, -1, -99, -500, BLANK};
    int value = 0;
    boolean visible = true;
    st_number_t number, reference;
    STlib_initNum(&number, 100, ST_Y, digits, &value, &visible, 3);
    STlib_initNum(&reference, 100, ST_Y, digits, &value, &visible, 3);

    // Read This! covers the bar after the widgets draw. On the first frame
    // back, M_Drawer has yet to clear inhelpscreens and no refresh is due.
    value = 100;
    screen = screens[0];
    STlib_updateNum(&number, true);
    memset(screens, 0xff, sizeof(screens));
    inhelpscreens = true;
    STlib_updateNum(&number, false);
    screen = screens[1];
    STlib_updateNum(&reference, true);
    if (memcmp(screens[0], screens[1], sizeof(screens[0])))
        I_Error("Unchanged digits still show the help screen on return");
    inhelpscreens = false;
    value = 0;

    // Doom refreshes the first frame after creating or showing the bar.
    boolean refresh = true;
    unsigned skipped = 0;
    srand(1);
    for (unsigned frame = 0; frame < 20000; ++frame)
    {
        const int previous = value;
        if (frame && rand() % 2)
            value = edges[rand() % (sizeof(edges) / sizeof(*edges))];
        if (rand() % 16 == 0)
        {
            visible = !visible;
            refresh = true;
        }
        if (refresh)
            memset(screens, 0, sizeof(screens));

        screen = screens[0];
        draws = 0;
        STlib_updateNum(&number, refresh);
        const boolean idle = !refresh && value == previous;
        if (idle && draws)
            I_Error("Frame %u redrew the unchanged number %d", frame, value);
        skipped += idle && visible;

        screen = screens[1];
        STlib_updateNum(&reference, true);
        if (memcmp(screens[0], screens[1], sizeof(screens[0])))
            I_Error("Frame %u shows a stale number instead of %d", frame,
                    value);
        refresh = rand() % 16 == 0;
    }
    if (!skipped)
        I_Error("No frame kept an unchanged number");
    return 0;
}
