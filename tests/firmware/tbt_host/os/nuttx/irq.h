#pragma once

typedef unsigned irqstate_t;
static inline irqstate_t enter_critical_section(void)
{
    return 0;
}
static inline void leave_critical_section(irqstate_t flags)
{
    (void)flags;
}
