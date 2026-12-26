#include <errno.h>
#include <nuttx/arch.h>
#include <nuttx/sched.h>
#include <nuttx/tls.h>
#include <stdlib.h>
#include <string.h>

#include "task/task.h"
#include "tls/tls.h"

#if defined(CONFIG_DEBUG_ASSERTIONS) || !defined(CONFIG_NDEBUG) ||             \
    !defined(NDEBUG)
#error "The oversized argv test needs the release path through task_setup.c"
#endif

#define STRINGIFY_(n) #n
#define STRINGIFY(n) STRINGIFY_(n)
#define CHECK(condition)                                                       \
    do                                                                         \
    {                                                                          \
        if (!(condition))                                                      \
        {                                                                      \
            up_puts("Stack check failed at line " STRINGIFY(__LINE__) "\n");   \
            for (;;)                                                           \
            {                                                                  \
            }                                                                  \
        }                                                                      \
    } while (0)

enum
{
    CAPACITY = 2048,
    GUARD = STACKFRAME_ALIGN,
};

static struct task_group_s group;
static struct tcb_s task;
static _Alignas(STACKFRAME_ALIGN) unsigned char storage[CAPACITY + 2 * GUARD];
static unsigned char *const stack = storage + GUARD;
static _Alignas(STACKFRAME_ALIGN) unsigned char arena[GUARD + CAPACITY];
static unsigned char *const pool = arena + GUARD;
static unsigned allocations;
static unsigned releases;
static size_t requested;

// Observe the allocator boundary without starting the kernel heap.
void *memalign(size_t alignment, size_t size)
{
    CHECK(alignment == STACKFRAME_ALIGN);
    CHECK(size % alignment == 0);
    requested = size;
    if (size > CAPACITY)
        return NULL;
    CHECK(allocations == releases);
    ++allocations;
    return pool;
}

void free(void *address)
{
    CHECK(address == pool && allocations == releases + 1);
    ++releases;
}

static void entry(void)
{
}

static void check_frame(void)
{
    const uintptr_t top = (uintptr_t)stack + CAPACITY;
    CHECK((uintptr_t)task.stack_base_ptr + task.adj_stack_size == top);
    CHECK((uintptr_t)task.xcp.regs == top - XCPTCONTEXT_SIZE);
    CHECK(!task.xcp.saved_regs);
    for (unsigned i = 0; i < XCPTCONTEXT_REGS; ++i)
    {
        uintreg_t expected = 0;
        if (i == REG_SP)
            expected = top;
        if (i == REG_PC)
            expected = (uintptr_t)entry;
        if (i == REG_IE)
            expected = 1;
        CHECK(task.xcp.regs[i] == expected);
    }
}

static void check_caller_stack(void)
{
    memset(storage, 0x5a, sizeof(storage));
    task.pid = 1;
    task.start = entry;
    task.group = &group;
    CHECK(up_use_stack(&task, NULL, CAPACITY) < 0);
    CHECK(up_use_stack(&task, stack + 1, CAPACITY) < 0);
    CHECK(up_use_stack(&task, stack, XCPTCONTEXT_SIZE) < 0);
    CHECK(up_use_stack(&task, stack, SIZE_MAX) < 0);
    CHECK(!task.stack_alloc_ptr);
    CHECK(up_use_stack(&task, stack, CAPACITY + 7) == 0);
    CHECK(task.stack_alloc_ptr == stack && task.stack_base_ptr == stack);
    CHECK(!(task.flags & TCB_FLAG_FREE_STACK));
    up_initial_state(&task);
    check_frame();

    CHECK(tls_init_info(&task) == 0);
    struct tls_info_s *tls = task.stack_alloc_ptr;
    CHECK((void *)tls == stack && tls->tl_tid == task.pid);
    CHECK(tls->tl_size >= sizeof(*tls) && tls->tl_size % STACKFRAME_ALIGN == 0);
    CHECK(task.stack_base_ptr == stack + tls->tl_size);
    for (unsigned i = sizeof(*tls); i < tls->tl_size; ++i)
        CHECK(stack[i] == 0);

    // The strings fit, but the argument frame would overlap the saved CPU.
    static char large[CAPACITY - XCPTCONTEXT_SIZE];
    memset(large, 'a', sizeof(large) - 1);
    char *args[] = {large, NULL};
    size_t available = task.adj_stack_size;
    CHECK(nxtask_setup_stackargs(&task, "demo", args) == -ENOMEM);
    CHECK(!up_stack_frame(&task, SIZE_MAX));
    CHECK(task.adj_stack_size == available && !tls->tl_argv);
    check_frame();
    args[0] = "one";
    CHECK(nxtask_setup_stackargs(&task, "demo", args) == 0);
    char **argv = tls->tl_argv;
    CHECK((void *)argv == stack + tls->tl_size);

    // Restart a used task without disturbing its existing TLS and arguments.
    memset(task.xcp.regs, 0xa5, XCPTCONTEXT_SIZE);
    task.xcp.saved_regs = task.xcp.regs;
    task.xcp.regs = NULL;
    up_initial_state(&task);
    check_frame();
    CHECK(tls->tl_tid == task.pid && tls->tl_argv == argv);
    CHECK(!strcmp(argv[0], "demo") && !strcmp(argv[1], "one") && !argv[2]);
    for (unsigned i = 0; i < GUARD; ++i)
        CHECK(storage[i] == 0x5a && stack[CAPACITY + i] == 0x5a);
    up_release_stack(&task, TCB_FLAG_TTYPE_TASK);
    CHECK(!releases && !task.stack_alloc_ptr && !task.stack_base_ptr);
    CHECK(!task.adj_stack_size && !task.xcp.regs);
}

static void check_owned_stack(void)
{
    task.flags = TCB_FLAG_TTYPE_PTHREAD;
    CHECK(up_create_stack(&task, SIZE_MAX, TCB_FLAG_TTYPE_PTHREAD) < 0);
    CHECK(!requested);
    CHECK(up_create_stack(&task, CAPACITY - 1, TCB_FLAG_TTYPE_PTHREAD) == 0);
    CHECK(requested == CAPACITY && task.adj_stack_size == CAPACITY);
    CHECK(task.stack_alloc_ptr == pool && task.stack_base_ptr == pool);
    CHECK(task.flags & TCB_FLAG_FREE_STACK);
    CHECK(up_use_stack(&task, pool, CAPACITY) == -EINVAL);
    CHECK(up_use_stack(&task, pool + GUARD, CAPACITY - GUARD) == -EINVAL);
    CHECK(up_use_stack(&task, pool - GUARD, CAPACITY) == -EINVAL);
    CHECK(task.stack_alloc_ptr == pool && !releases);
    CHECK(up_create_stack(&task, CAPACITY + 1, TCB_FLAG_TTYPE_PTHREAD) ==
          -ENOMEM);
    CHECK(task.stack_alloc_ptr == pool && !releases);
    CHECK(up_use_stack(&task, stack, CAPACITY) == 0);
    CHECK(releases == 1 && task.flags == TCB_FLAG_TTYPE_PTHREAD);
    up_release_stack(&task, TCB_FLAG_TTYPE_PTHREAD);
    CHECK(up_create_stack(&task, CONFIG_PTHREAD_STACK_MIN,
                          TCB_FLAG_TTYPE_PTHREAD) == 0);
    up_initial_state(&task);
    CHECK(tls_init_info(&task) == 0);
    CHECK(!up_stack_frame(&task, 1));
    CHECK((uintptr_t)task.stack_base_ptr + task.adj_stack_size ==
          (uintptr_t)pool + CONFIG_PTHREAD_STACK_MIN);
    up_release_stack(&task, TCB_FLAG_TTYPE_PTHREAD);
    up_release_stack(&task, TCB_FLAG_TTYPE_PTHREAD);
    CHECK(allocations == 2 && releases == 2);
    CHECK(!task.stack_alloc_ptr && !task.stack_base_ptr &&
          !task.adj_stack_size);
    CHECK(task.flags == TCB_FLAG_TTYPE_PTHREAD);
}

void __wrap_nx_start(void)
{
    extern unsigned char __idle_base[];
    task.group = &group;
    up_initial_state(&task);
    CHECK(task.stack_alloc_ptr == __idle_base &&
          task.stack_base_ptr == __idle_base);
    CHECK(task.adj_stack_size == CONFIG_IDLETHREAD_STACKSIZE && !task.xcp.regs);
    CHECK(up_stack_frame(&task, 1) == __idle_base);
    for (unsigned i = 0; i < STACKFRAME_ALIGN; ++i)
        CHECK(__idle_base[i] == 0);
    up_release_stack(&task, TCB_FLAG_TTYPE_KERNEL);
    check_caller_stack();
    check_owned_stack();
    up_puts("OK\n");
    for (;;)
    {
    }
}
