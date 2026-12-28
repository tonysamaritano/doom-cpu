#pragma once
#include <stdint.h>

enum
{
    MENU_WIDTH = 320,
    MENU_HEIGHT = 200,
    MENU_SIZE = MENU_WIDTH * MENU_HEIGHT
};
enum page
{
    PLAY,
    INFO,
    SHELL,
    DETAILS,
    TERMINAL,
    RESET_NEEDED,
    CHOICE_COUNT = DETAILS
};

uint16_t menu_color(unsigned index);
void menu_open(uint8_t *frame);
void menu_draw(enum page page);
void menu_close(void);
