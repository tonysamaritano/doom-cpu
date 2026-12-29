#pragma once
#include <stdbool.h>

// The supervisor publishes availability. The shell requests a transition,
// and a failed ownership check takes the console offline until reset.
enum session_state
{
    OFF,
    MENU,
    REQUESTED,
    ACTIVE,
    STOPPING
};

void session_set(enum session_state next);
bool session_offline(void);
bool session_requested(void);
bool session_quitting(void);
void session_fault(void) __attribute__((noreturn));
