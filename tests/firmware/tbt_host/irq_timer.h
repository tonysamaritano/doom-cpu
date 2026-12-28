#pragma once
#include <stdint.h>

enum
{
    IRQ_TIMER_HZ = 65000000
};
extern uint64_t now;
static inline uint64_t timer_ticks(void)
{
    return now;
}
