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
    la    r3, __idle_base
    li    r4, 0xdeadbeef
    lw    r5, 0(r3)
    bne   r4, r5, .failed
    lw    r5, -4(sp)
    bne   r4, r5, .failed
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
       Poison all three regions so a zero-filled simulator cannot pass. */
    li    r10, IRQ_TIMER_BASE
    lw    r11, IRQ_TIMER_ENABLE(r10)
    bne   r11, r0, .heap
    li    r11, IRQ_TIMER
    sw    r11, IRQ_TIMER_ENABLE(r10)
    sw    r0, 0(r3)
    sw    r0, -4(sp)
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
