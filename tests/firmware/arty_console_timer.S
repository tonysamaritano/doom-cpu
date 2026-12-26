    .include "soc.inc"
    .include "access_fault.inc"
    .include "report_ok.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    /* Run from DDR after the ordinary ROM upload. Keep the younger
       store sentinel in scratch, on the no-fault path. */
    li    r7, SCRATCH_BASE
    sw    r7, 0(r7)
    la    r20, .handler
    csrw  trap_vector, r20
    fault lw, (IRQ_TIMER_BASE + IRQ_TIMER_COMPARE_LO), 5
    fault sb, (IRQ_TIMER_BASE + IRQ_TIMER_ENABLE), 7
    fault sw, (IRQ_TIMER_BASE + IRQ_TIMER_PENDING), 7
    fault lw, (IRQ_TIMER_BASE + IRQ_TIMER_SIZE - 4), 5
    fault lw, (IRQ_TIMER_BASE + IRQ_TIMER_SIZE), 5

    li    r8, IRQ_TIMER_BASE
    lw    r9, IRQ_TIMER_ENABLE(r8)
    bne   r9, r0, .failed
    la    r20, .interrupt
    csrw  trap_vector, r20
    li    r10, IRQ_TIMER
    li    r11, 0                     /* Number of interrupts serviced. */
    li    r12, 1
    csrw  interrupt_enable, r12

    /* A past deadline must survive masking at the peripheral. */
    sw    r0, IRQ_TIMER_COMPARE_LO(r8)
    sw    r0, IRQ_TIMER_COMPARE_HI(r8)
.pending:
    lw    r9, IRQ_TIMER_PENDING(r8)
    andi  r9, r9, IRQ_TIMER
    beq   r9, r0, .pending
    bne   r11, r0, .failed
    sw    r10, IRQ_TIMER_ENABLE(r8)
.first:
    beq   r11, r0, .first
    bne   r11, r12, .failed

    /* Repeat with global delivery masked, then wait for a live deadline
       while making distinct DDR accesses on the cached data port. */
    csrw  interrupt_enable, r0
    sw    r0, IRQ_TIMER_COMPARE_LO(r8)
    sw    r0, IRQ_TIMER_COMPARE_HI(r8)
    lw    r9, IRQ_TIMER_PENDING(r8)
    andi  r9, r9, IRQ_TIMER
    beq   r9, r0, .failed
    bne   r11, r12, .failed
    csrw  interrupt_enable, r12
.second:
    beq   r11, r12, .second
    li    r12, 2
    bne   r11, r12, .failed
    li    r13, SRAM0_BASE
    lw    r9, IRQ_TIMER_COUNT_LO(r8)
    addi  r9, r9, 1500
    sw    r9, IRQ_TIMER_COMPARE_LO(r8)
    sw    r0, IRQ_TIMER_COMPARE_HI(r8)
.traffic:
    sw    r13, 0(r13)
    lw    r14, 0(r13)
    bne   r13, r14, .failed
    addi  r13, r13, 16
    beq   r11, r12, .traffic
    li    r12, 3
    bne   r11, r12, .failed
    lw    r14, IRQ_TIMER_COUNT_LO(r8)
    bltu  r14, r9, .failed
    report_ok
.stop:
    jal   r0, .stop

    /* Only r20 and r21 are scratch here. A stale retrigger fails either
       the pending check or the exact interrupt count at the return PC. */
.interrupt:
    csrr  r20, trap_cause
    li    r21, 0x8000000b
    bne   r20, r21, .failed
    csrr  r20, trap_value
    bne   r20, r0, .failed
    lw    r20, IRQ_TIMER_PENDING(r8)
    andi  r20, r20, IRQ_TIMER
    beq   r20, r0, .failed
    /* Park the next deadline far in the future. Its low word echoes
       the exact COUNT value returned to this handler for the trace. */
    lw    r21, IRQ_TIMER_COUNT_LO(r8)
    sw    r21, IRQ_TIMER_COMPARE_LO(r8)
    li    r21, -1
    addi  r11, r11, 1
    sw    r21, IRQ_TIMER_COMPARE_HI(r8)
    tret

.bad_store:
.failed:
    /* Report an unexpected trap or a bad result on the same UART. */
    csrw  interrupt_enable, r0
    li    r5, UART0_BASE
    li    r3, 'F'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
    jal   r0, .stop

    fault_handler
