    .include "soc.inc"
    .include "report_ok.inc"

    /* Use odd lengths to catch a skipped last word. */
    .data
    .balign 16
.initialized:
    .long 0x31415926
    .byte 0x45
    .bss
    .balign 16
.zeroed:
    .space 17
    .text
    .globl nx_start
nx_start:
    csrr  r3, interrupt_enable
    bne   r3, r0, .failed
    csrr  r3, trap_vector
    beq   r3, r0, .failed
    li    r3, STACK_TOP
    bne   sp, r3, .failed
    /* The IRQ guard is 16 bytes. The idle guard must fit a full frame. */
    li    r3, 0
    jal   r1, up_get_intstackbase
    la    r4, __irq_base
    bne   r3, r4, .failed
    la    r4, __irq_guard
    addi  r5, r3, -16
    bne   r4, r5, .failed
    li    r5, SCRATCH_BASE
    bltu  r4, r5, .failed
    la    r4, __irq_size
    add   r3, r3, r4
    la    r4, __irq_top
    bne   r3, r4, .failed
    la    r4, __idle_guard
    bne   r3, r4, .failed
    addi  r3, r3, 144
    la    r4, __idle_base
    bne   r3, r4, .failed
    la    r4, __idle_size
    add   r3, r3, r4
    bne   r3, sp, .failed
    la    r3, __irq_guard
    li    r4, 0xdeadbeef
.painted:
    lw    r5, 0(r3)
    bne   r4, r5, .failed
    addi  r3, r3, 4
    bne   r3, sp, .painted
    la    r6, .initialized
    lw    r7, 0(r6)
    li    r8, 0x31415926
    bne   r7, r8, .failed
    lbu   r7, 4(r6)
    li    r8, 0x45
    bne   r7, r8, .failed
    la    r9, .zeroed
    lw    r7, 0(r9)
    bne   r7, r0, .failed
    lbu   r7, 16(r9)
    bne   r7, r0, .failed

    /* The timer has no deadline. Its enable bit marks the second entry.
       Poison the stacks, guards, data and BSS before restarting. */
    li    r10, IRQ_TIMER_BASE
    lw    r11, IRQ_TIMER_ENABLE(r10)
    bne   r11, r0, .heap
    li    r11, IRQ_TIMER
    sw    r11, IRQ_TIMER_ENABLE(r10)
    la    r3, __irq_guard
.poison:
    sw    r0, 0(r3)
    addi  r3, r3, 4
    bne   r3, sp, .poison
    sw    r0, 0(r6)
    sb    r0, 4(r6)
    sw    r8, 0(r9)
    sb    r8, 16(r9)
    csrw  trap_vector, r0
    li    r12, 1
    csrw  interrupt_enable, r12
    jal   r0, _start

.heap:
    sw    r0, IRQ_TIMER_ENABLE(r10)
    addi  sp, sp, -16
    addi  r3, sp, 0
    addi  r4, sp, 4
    jal   r1, up_allocate_heap
    lw    r3, 0(sp)
    lw    r4, 4(sp)
    la    r5, .zeroed + 17
    bltu  r3, r5, .failed
    andi  r5, r3, 15
    bne   r5, r0, .failed
    li    r5, SRAM0_BASE
    bltu  r3, r5, .failed
    li    r5, SRAM0_BASE + SRAM0_SIZE
    bgeu  r3, r5, .failed
    add   r4, r3, r4
    bne   r4, r5, .failed
    sw    r3, 0(r3)
    sw    r4, -4(r4)
    lw    r5, 0(r3)
    bne   r3, r5, .failed
    lw    r5, -4(r4)
    bne   r4, r5, .failed
    report_ok
.failed:
    jal   r0, .failed
