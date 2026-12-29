#pragma once

struct tcb_s
{
    unsigned adj_stack_size;
};

static inline void nxsched_foreach(void (*visit)(struct tcb_s *, void *),
                                   void *arg)
{
    visit(&(struct tcb_s){1024}, arg);
    visit(&(struct tcb_s){4096}, arg);
}
