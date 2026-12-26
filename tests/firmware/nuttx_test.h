#pragma once

#include <nuttx/arch.h>

#define STRINGIFY_(n) #n
#define STRINGIFY(n) STRINGIFY_(n)
#define CHECK(condition)                                                       \
    do                                                                         \
    {                                                                          \
        if (!(condition))                                                      \
        {                                                                      \
            up_puts(__FILE_NAME__                                              \
                    " check failed at line " STRINGIFY(__LINE__) "\n");        \
            for (;;)                                                           \
            {                                                                  \
            }                                                                  \
        }                                                                      \
    } while (0)
