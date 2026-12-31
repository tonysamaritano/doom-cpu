#pragma once
#include "indexed_frame.h"
#include <stdint.h>

enum page
{
    PLAY,
    INFO,
    SHELL,
    DETAILS,
    TERMINAL,
    RESUME,
    QUIT_GAME,
    RESET_NEEDED,
    CHOICE_COUNT = DETAILS
};

uint16_t menu_color(unsigned index);
void menu_open(uint8_t *frame);
void menu_draw(enum page page);
void menu_close(void);

enum
{
    LAUNCH_FRAMES = 8,
    PAN_STEPS = 5,
    LOAD_CELLS = 20
};
void menu_pan(enum page from, enum page to, unsigned step);
void menu_splash(unsigned cells);
void menu_launch(unsigned step);
void menu_bad_data(void);

#ifdef TBT_STORAGE
struct catalog;
void menu_installed(const struct catalog *apps);
void menu_apps(const struct catalog *apps, unsigned selected);

enum library_item
{
    INTERNAL,
    CARD,
    RECEIVE,
    RESCAN
};
void menu_library(enum library_item item, const char *title, const char *space,
                  const char *status, const char *activity, unsigned cells);
#endif
