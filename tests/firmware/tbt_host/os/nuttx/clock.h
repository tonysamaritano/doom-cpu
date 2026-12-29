#pragma once
#include <time.h>

struct cpuload_s
{
    unsigned active, total;
};

static inline void clock_systime_timespec(struct timespec *time)
{
    *time = (struct timespec){.tv_sec = 745};
}

static inline int clock_cpuload(int pid, struct cpuload_s *load)
{
    *load = (struct cpuload_s){17, 50};
    return pid == 0 ? 0 : -1;
}
