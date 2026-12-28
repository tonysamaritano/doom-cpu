#pragma once

#include <stdbool.h>

bool launcher_home(bool boot);
void launcher_error(void);
void launcher_wait(bool bypass);
bool launcher_pause(void);

#ifdef TBT_COLD
bool cold_load(bool bypass);
#endif
