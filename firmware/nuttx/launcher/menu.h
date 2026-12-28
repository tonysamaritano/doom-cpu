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
