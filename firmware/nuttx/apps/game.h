#pragma once

#include <stdbool.h>

int doom_main(int argc, char **argv);
int game_spawn(const char *name, int (*entry)(int, char **));
int doom_spawn(int (*entry)(int, char **));
bool doom_stack_start(void);
bool doom_stack_intact(void);

// Reset the deferred prefixes only after the previous owner has retired.
void doom_prepare_memory(void);
int doom_run(void);
int heretic_run(void);

// Also called on termination during startup. Never sleep, print or wait
// indefinitely. A failed release must prevent a successful task exit.
bool doom_release(void);
