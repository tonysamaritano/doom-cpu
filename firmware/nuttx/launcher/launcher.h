#pragma once

#include <stdbool.h>

bool launcher_home(bool boot);
void launcher_error(void);
void launcher_wait(bool bypass);
bool launcher_pause(void);

#ifdef TBT_STORAGE
void launcher_indexed(void);
enum library_key
{
    LIB_OPEN,
    LIB_HOME,
    LIB_PREV,
    LIB_NEXT
};
enum library_key launcher_library_key(void);
bool launcher_cancel(void);
#endif

#ifdef TBT_COLD
bool cold_load(bool bypass);
#endif
