#pragma once
#include "console_image.h"
#include <stdbool.h>

// MENU is the only state that accepts a new owner. Only the supervisor
// returns the console to MENU, after retiring the child or closing files.
enum session_state
{
    OFF,
    MENU,
    INSPECT,
    BROWSE,
    LIBRARY,
    TRANSFER,
    REQUESTED,
    ACTIVE,
    STOPPING
};

void session_open(struct game_image builtin);
void session_menu(void);
void session_close(void);
bool session_claim(enum session_state next);
bool session_choose(enum session_state next);
bool session_publish(struct game_image image);
bool session_select(const uint8_t *bytes, size_t size);
bool session_begin(void);
enum session_state session_action(void);
bool session_offline(void);
bool session_requested(void);
bool session_quitting(void);
void session_fault(void) __attribute__((noreturn));
