#include <arch/irq.h>

/* A pending interrupt may run between the read and write. Trap return
 * restores this task's registers and mask before the write resumes. */
    .text
    .globl up_irq_save
up_irq_save:
    csrr r3, interrupt_enable
    csrw interrupt_enable, r0
    ret

    .globl up_irq_restore
up_irq_restore:
    csrw interrupt_enable, r3
    ret

    .globl up_irq_enable
up_irq_enable:
    csrr r3, interrupt_enable
    li   r4, 1
    csrw interrupt_enable, r4
    ret

    .globl up_getsp
up_getsp:
    addi r3, sp, 0
    ret

    /* Diagnostics need the state at the call, even when the caller
       already has interrupts masked. Save r4 before reading the CSR. */
    .section .text.up_saveusercontext,"ax",@progbits
    .globl up_saveusercontext
up_saveusercontext:
    .irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    sw   r\n, (4 * \n)(r3)
    .endr
    csrr r4, interrupt_enable
    sw   r1, (4 * REG_PC)(r3)
    sw   r4, (4 * REG_IE)(r3)
    sw   r0, (4 * (REG_IE + 1))(r3)
    sw   r0, (4 * (REG_IE + 2))(r3)
    li   r3, 0
    ret
