#include <errno.h>
#include <fcntl.h>
#include <malloc.h>
#include <nuttx/irq.h>
#include <nuttx/mm/mm.h>
#include <nuttx/sched.h>
#include <pthread.h>
#include <sched.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "nuttx_test.h"

enum
{
    CHILD_PRIORITY = CONFIG_INIT_PRIORITY + 1,
    LOW_PRIORITY = CONFIG_INIT_PRIORITY - 1,
    CYCLES = 1000,
    STACK_BYTES = CONFIG_DEFAULT_TASK_STACKSIZE
};
static char *const arguments[] = {"one", "two", NULL};
static volatile unsigned tasks, threads, starts;

static struct
{
    uint32_t low[4];
    _Alignas(STACKFRAME_ALIGN) uint8_t stack[STACK_BYTES];
    uint32_t high[4];
} storage;

extern void __real_mm_free(struct mm_heap_s *heap, void *mem);

// An invalid free can reach the allocator's delay list before the next
// allocation notices it. Check the address at the call instead.
void __wrap_mm_free(struct mm_heap_s *heap, void *mem)
{
    CHECK((uintptr_t)mem - (uintptr_t)&storage >= sizeof(storage));
    __real_mm_free(heap, mem);
}

static void check_entry(int argc, char **argv)
{
    CHECK(argc == 3 && !strcmp(argv[1], "one") && !strcmp(argv[2], "two"));
    CHECK(!up_interrupt_context() && up_irq_save() == 1);
    up_irq_enable();
}

static int restart(int argc, char **argv)
{
    static uintptr_t sp;
    static char **original;
    static pid_t pid;
    check_entry(argc, argv);
    struct tcb_s *self = nxsched_get_tcb(getpid());
    CHECK(self->stack_alloc_ptr == storage.stack &&
          !(self->flags & TCB_FLAG_FREE_STACK));
    CHECK((uintptr_t)self->stack_base_ptr + self->adj_stack_size ==
          (uintptr_t)(storage.stack + sizeof(storage.stack)));
    if (++starts == 1)
    {
        sp = up_getsp();
        original = argv;
        pid = getpid();
        // Make the child ready but no longer running. Its parent restarts
        // it before this call can return to the old context.
        const struct sched_param lower = {.sched_priority = LOW_PRIORITY};
        CHECK(sched_setparam(0, &lower) == 0);
        CHECK(false);
    }
    CHECK(starts == 2 && up_getsp() == sp && argv == original &&
          getpid() == pid);
    return 0;
}

static void check_restart(void)
{
    memset(&storage, 0x5a, sizeof(storage));
    CHECK(task_create_with_stack("bad", CHILD_PRIORITY, storage.stack + 1,
                                 sizeof(storage.stack) - 1, restart,
                                 arguments) < 0);
    CHECK(!starts && errno == EINVAL);
    pid_t pid =
        task_create_with_stack("again", CHILD_PRIORITY, storage.stack,
                               sizeof(storage.stack), restart, arguments);
    CHECK(pid > 0 && starts == 1);
    CHECK(task_restart(pid) == 0 && starts == 2);
    CHECK(nxsched_get_tcb(pid) == NULL);
    for (unsigned i = 0; i < 4; ++i)
        CHECK(storage.low[i] == 0x5a5a5a5a && storage.high[i] == 0x5a5a5a5a);
}

static int child(int argc, char **argv)
{
    check_entry(argc, argv);
    // Leave a descriptor to be closed by the last member of the group.
    CHECK(open("/dev/console", O_WRONLY) >= 0);
    if (++tasks & 1)
        exit(3);
    return 5;
}

static void *thread(void *arg)
{
    CHECK(arg == &storage && !up_interrupt_context());
    if (++threads & 1)
        pthread_exit(NULL);
    return NULL;
}

void test_lifetime(void)
{
    pthread_attr_t attr;
    struct sched_param higher = {.sched_priority = CHILD_PRIORITY};
    CHECK(pthread_attr_init(&attr) == 0);
    CHECK(pthread_attr_setstacksize(&attr, PTHREAD_STACK_MIN) == 0);
    CHECK(pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED) == 0);
    CHECK(pthread_attr_setinheritsched(&attr, PTHREAD_EXPLICIT_SCHED) == 0);
    CHECK(pthread_attr_setschedparam(&attr, &higher) == 0);

    // Each child runs at higher priority and must exit before create returns.
    // mallinfo walks the heap, draining NuttX's delayed free list first.
    int before = mallinfo().fordblks;
    check_restart();
    CHECK(mallinfo().fordblks == before);
    for (unsigned i = 1; i <= CYCLES; ++i)
    {
        pid_t id =
            task_create("child", CHILD_PRIORITY, STACK_BYTES, child, arguments);
        CHECK(id > 0 && tasks == i && !nxsched_get_tcb(id));
    }
    CHECK(mallinfo().fordblks == before);
    for (unsigned i = 1; i <= CYCLES; ++i)
    {
        pthread_t id;
        CHECK(pthread_create(&id, &attr, thread, &storage) == 0);
        CHECK(threads == i && !nxsched_get_tcb(id));
    }
    CHECK(mallinfo().fordblks == before);
    CHECK(pthread_attr_destroy(&attr) == 0);
    up_puts("Lifetimes verified");
}
