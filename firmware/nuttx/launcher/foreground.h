#pragma once

#include "buttons.h"

enum foreground
{
    DASHBOARD = 1,
    GAME
};

// The supervisor runs only before or after the child. Within the child,
// the game and the pause menu run synchronously. The renderer and TP1
// write the linked framebuffer directly, so a transfer out of GAME must
// stop the game loop and drain outstanding jobs before lending the pixels.
bool foreground_game(bool (*drain)(void));
// Pass an optional FRAME_SIZE buffer to keep the last indexed picture.
bool foreground_release(uint8_t *frame);
bool foreground_menu(void);
bool foreground_idle(enum foreground owner);
uint8_t *foreground_pixels(enum foreground owner);
void foreground_palette(enum foreground owner, const uint8_t *colors);
void foreground_color(enum foreground owner, unsigned index, uint16_t color);
void foreground_stream(const uint8_t dest[6], const uint8_t src[6],
                       uint32_t local, uint32_t peer, uint16_t port,
                       uint32_t session);
void foreground_present(enum foreground owner, bool mirror);
enum button_result foreground_take(enum foreground owner,
                                   struct button_sample *sample);
struct button_sample foreground_sync(enum foreground owner);
