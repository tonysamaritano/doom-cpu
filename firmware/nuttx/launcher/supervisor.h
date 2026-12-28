#pragma once
#include <stdbool.h>

int session_listener(void);
bool session_requested(void);
bool session_quitting(void);
bool game_heap_open(void);
void game_heap_close(void);
void session_fault(void) __attribute__((noreturn));
