#include "trap.h"

    /* r2 is the frame pointer until the last load. Its slot holds the
       stack pointer from before entry, even across a task switch. */
    .macro registers op
    .irp n,1,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    \op   r\n, (4 * \n)(sp)
    .endr
    .endm

    .text
    .globl rd32_switch
rd32_switch:
    .long RD32_SWITCH_WORD
    ret

    .globl rd32_install_trap_vector
rd32_install_trap_vector:
    la    r3, rd32_trap_entry
    csrw  trap_vector, r3
    ret

    .globl rd32_trap_entry
rd32_trap_entry:
    addi  sp, sp, -XCPTCONTEXT_SIZE
    registers sw
    addi  r6, sp, XCPTCONTEXT_SIZE
    csrr  r7, trap_pc
    csrr  r8, interrupt_enable
    csrw  interrupt_enable, r0
    sw    r0, 0(sp)
    sw    r6, (4 * REG_SP)(sp)
    sw    r7, (4 * REG_PC)(sp)
    sw    r8, (4 * REG_IE)(sp)
    sw    r0, (4 * (REG_IE + 1))(sp)
    sw    r0, (4 * (REG_IE + 2))(sp)

    /* Exit already runs on the IRQ stack. Reusing the top then would
       overwrite the fault frame or an active teardown call. */
    addi  r3, sp, 0
    csrr  r4, trap_cause
    csrr  r5, trap_value
    la    r7, __irq_base
    la    r8, __irq_top
    bltu  r6, r7, .Lfresh
    bgeu  r8, r6, .Ldispatch
.Lfresh:
    addi  sp, r8, 0
.Ldispatch:
    jal   r1, rd32_dispatch

    /* C returns the frame to resume. The core defers interrupts until tret. */
    addi  sp, r3, 0
    lw    r3, (4 * REG_PC)(sp)
    csrw  trap_pc, r3
    lw    r3, (4 * REG_IE)(sp)
    csrw  interrupt_enable, r3
    registers lw
    lw    sp, (4 * REG_SP)(sp)
    tret
