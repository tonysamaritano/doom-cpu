#pragma once
#include <stdbool.h>
#include <stdint.h>

// Network service, in task context.
bool viewer_keyboard_start(void);
void viewer_keyboard_report(uint32_t held, uint32_t taps);
void viewer_keyboard_release(void);

// Game, with the scheduler locked. No device calls in a tic.
uint32_t keyboard_sample(bool viewer_live);
void keyboard_baseline(uint32_t preserve);

// Entry point for a second keyboard task. Pass its event-mode node as
// argv[1] when the board registers the additional lower half.
int keyboard_listen(int argc, char **argv);
