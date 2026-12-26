#pragma once

#include <rd32_soc.h>
#include <stdint.h>

static inline uint32_t timer_word(uintptr_t offset)
{
    return *(volatile const uint32_t *)(IRQ_TIMER_BASE + offset);
}

static inline void timer_write(uintptr_t offset, uint32_t value)
{
    *(volatile uint32_t *)(IRQ_TIMER_BASE + offset) = value;
}
