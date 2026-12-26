#include <arch/irq.h>

    .globl __frame_size
    .equ __frame_size, XCPTCONTEXT_SIZE
    .globl __idle_size
    .equ __idle_size, CONFIG_IDLETHREAD_STACKSIZE
    .globl __irq_size
    .equ __irq_size, CONFIG_ARCH_INTERRUPTSTACK
    .section .text.start,"ax",@progbits
    .globl _start
_start:
    csrw  interrupt_enable, r0
    /* A fault before up_irqinitialize must not re-enter the loader. */
    la    r3, .Lhalt
    csrw  trap_vector, r3
    la    sp, __idle_top
    /* Both downward-growing stacks and their guards are contiguous. */
    la    r3, __irq_guard
    li    r4, 0xdeadbeef
.Lpaint:
    sw    r4, 0(r3)
    addi  r3, r3, 4
    bne   r3, sp, .Lpaint

    la    r3, __early_data_load
    la    r4, __early_data_start
    la    r5, __data_end
    beq   r4, r5, .Lbss
.Lcopy:
    lw    r6, 0(r3)
    sw    r6, 0(r4)
    addi  r3, r3, 4
    addi  r4, r4, 4
    bne   r4, r5, .Lcopy
.Lbss:
    la    r4, __early_bss_start
    la    r5, __heap_start
    beq   r4, r5, .Lready
.Lclear:
    sw    r0, 0(r4)
    addi  r4, r4, 4
    bne   r4, r5, .Lclear
.Lready:
#ifdef CONFIG_RD32_BOARD_PREINIT
    jal   r1, rd32_board_preinit
#endif
    jal   r1, nx_start
.Lhalt:
    /* Fault again to halt with the original trap registers intact. */
    .long 0

    .text
    .globl up_get_intstackbase
up_get_intstackbase:
    la    r3, __irq_base
    ret
