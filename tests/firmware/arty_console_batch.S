    .include "soc.inc"
    .include "report_ok.inc"

    /* Poll raw availability and pending separately, with traps masked.
       Time the first batch and a lone trailing byte in the same burst. */
    .equ CHAR_TICKS, 10 * IRQ_UART_CLKS_PER_BIT
    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r5, UART0_BASE
    li    r8, IRQ_TIMER_BASE
    li    r3, 'R'
    jal   r1, uart_tx_byte
    li    r3, 'X'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
    li    r9, (IRQ_UART_RX_TRIGGER - 1) * CHAR_TICKS
    jal   r1, .measure
    li    r10, IRQ_UART_RX_TRIGGER
    li    r11, 'a'
.drain:
    lbu   r12, 0(r5)
    bne   r12, r11, .failed
    addi  r10, r10, -1
    bne   r10, r0, .drain
    li    r9, 2 * CHAR_TICKS
    jal   r1, .measure
    lbu   r12, 0(r5)
    li    r11, 'b'
    bne   r12, r11, .failed
    report_ok
.stop:
    jal   r0, .stop

.measure:
    lbu   r12, IRQ_UART_STATUS(r5)
    andi  r12, r12, IRQ_UART_RX_VALID
    beq   r12, r0, .measure
    lw    r13, IRQ_TIMER_COUNT_LO(r8)
.pending:
    lw    r12, IRQ_TIMER_PENDING(r8)
    andi  r12, r12, IRQ_UART_RX
    beq   r12, r0, .pending
    lw    r14, IRQ_TIMER_COUNT_LO(r8)
    sub   r14, r14, r13
    /* Leave a quarter character for polling, MMIO and cache misses.
       The unit tests check the exact edge. */
    li    r15, CHAR_TICKS / 4
    sub   r16, r9, r15
    bltu  r14, r16, .failed
    add   r16, r9, r15
    bltu  r16, r14, .failed
    ret
.failed:
    li    r3, 'F'
    jal   r1, uart_tx_byte
    jal   r0, .stop
