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
