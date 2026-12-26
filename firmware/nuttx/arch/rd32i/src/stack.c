#include <errno.h>
#include <nuttx/arch.h>
#include <nuttx/irq.h>
#include <nuttx/kmalloc.h>
#include <nuttx/sched.h>
#include <nuttx/tls.h>
#include <string.h>

// TLS and arguments grow up from the allocation. Preserve at least the
// execution space of a minimum-sized pthread after its TLS allocation.
#define TLS_BYTES STACKFRAME_ALIGN_UP(sizeof(struct tls_info_s))
_Static_assert(CONFIG_PTHREAD_STACK_MIN > TLS_BYTES + XCPTCONTEXT_SIZE,
               "Minimum stack cannot hold TLS and a saved context");
_Static_assert(CONFIG_PTHREAD_STACK_MIN % STACKFRAME_ALIGN == 0,
               "Minimum stack must be aligned");

void up_release_stack(struct tcb_s *tcb, uint8_t ttype)
{
    // The flat build uses one heap for all thread types.
    (void)ttype;
    if (tcb->flags & TCB_FLAG_FREE_STACK)
        kumm_free(tcb->stack_alloc_ptr);
    tcb->flags &= ~TCB_FLAG_FREE_STACK;
    tcb->stack_alloc_ptr = NULL;
    tcb->stack_base_ptr = NULL;
    tcb->adj_stack_size = 0;
    tcb->xcp = (struct xcptcontext){0};
}

int up_use_stack(struct tcb_s *tcb, void *stack, size_t size)
{
    // NuttX locates TLS at stack_alloc_ptr. Aligning only stack_base_ptr
    // would make the scheduler read the wrong address.
    uintptr_t base = (uintptr_t)stack;
    if (!stack || (base & STACK_ALIGN_MASK) || size > UINTPTR_MAX - base ||
        size < CONFIG_PTHREAD_STACK_MIN)
        return -EINVAL;

    // Replacing an owned stack will invalidate the entire old allocation.
    if (tcb->flags & TCB_FLAG_FREE_STACK)
    {
        uintptr_t top = (uintptr_t)tcb->stack_base_ptr + tcb->adj_stack_size;
        if (base < top && base + size > (uintptr_t)tcb->stack_alloc_ptr)
            return -EINVAL;
    }

    up_release_stack(tcb, tcb->flags & TCB_FLAG_TTYPE_MASK);
    tcb->stack_alloc_ptr = stack;
    tcb->stack_base_ptr = stack;
    tcb->adj_stack_size = STACKFRAME_ALIGN_DOWN(size);
    return 0;
}

int up_create_stack(struct tcb_s *tcb, size_t size, uint8_t ttype)
{
    (void)ttype;
    if (size < CONFIG_PTHREAD_STACK_MIN ||
        size > SIZE_MAX - STACKFRAME_ALIGN_MASK)
        return -EINVAL;

    size = STACKFRAME_ALIGN_UP(size);
    void *stack = kumm_memalign(STACK_ALIGNMENT, size);
    if (!stack)
        return -ENOMEM;

    int result = up_use_stack(tcb, stack, size);
    if (result < 0)
        kumm_free(stack);
    else
        tcb->flags |= TCB_FLAG_FREE_STACK;
    return result;
}

void *up_stack_frame(struct tcb_s *tcb, size_t size)
{
    if (!size || size > SIZE_MAX - STACKFRAME_ALIGN_MASK)
        return NULL;
    size = STACKFRAME_ALIGN_UP(size);
    if (size > tcb->adj_stack_size ||
        tcb->adj_stack_size - size < CONFIG_PTHREAD_STACK_MIN - TLS_BYTES)
        return NULL;

    unsigned char *frame = tcb->stack_base_ptr;
    memset(frame, 0, size);
    tcb->stack_base_ptr = frame + size;
    tcb->adj_stack_size -= size;
    return frame;
}
