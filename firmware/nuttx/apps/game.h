#pragma once

#include <stdbool.h>

// The flat image retains engine globals until the next boot. Run once.
void doom_prepare_memory(void);
int doom_run(void);

// Also called on termination during startup. Never sleep, print or wait
// indefinitely. A failed release must prevent a successful task exit.
bool doom_release(void);
