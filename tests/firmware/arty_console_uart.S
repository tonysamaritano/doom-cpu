    .include "soc.inc"
    .include "report_ok.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r5, UART0_BASE
    li    r8, IRQ_TIMER_BASE
    la    r9, .handler
    csrw  trap_vector, r9
    li    r10, 0
    li    r11, 1
    li    r12, IRQ_UART_TX
    li    r13, IRQ_UART_RX
    li    r14, IRQ_UART_ERROR

    /* TX ready and a masked deadline must both be visible. Enable only
       TX and require a single entry. The handler disables that source. */
    sw    r0, IRQ_TIMER_COMPARE_LO(r8)
    sw    r0, IRQ_TIMER_COMPARE_HI(r8)
    sw    r12, IRQ_TIMER_ENABLE(r8)
    csrw  interrupt_enable, r11
.wait_tx:
    beq   r10, r0, .wait_tx
    bne   r10, r11, .failed
    sw    r13, IRQ_TIMER_ENABLE(r8)
    li    r3, 'R'
    jal   r1, uart_tx_byte
    li    r3, 'X'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
.wait_rx:
    beq   r10, r11, .wait_rx
    li    r9, '@'
    bne   r15, r9, .failed

    /* The host fills the queue and sends '!'. Only overrun can interrupt.
       Its handler clears the error and frees one slot for the final '#'. */
    sw    r14, IRQ_TIMER_ENABLE(r8)
    li    r11, 2
.wait_error:
    beq   r10, r11, .wait_error
    li    r11, 3
    bne   r10, r11, .failed
    sw    r0, IRQ_TIMER_ENABLE(r8)
    li    r9, '0'
    bne   r15, r9, .failed
    li    r9, 1
    li    r11, IRQ_UART_RX_DEPTH
.drain:
    lbu   r15, 0(r5)
    andi  r16, r9, 7
    addi  r16, r16, '0'
    bne   r15, r16, .failed
    addi  r9, r9, 1
    bne   r9, r11, .drain
    li    r11, 3
    sw    r13, IRQ_TIMER_ENABLE(r8)
.recovery:
    beq   r10, r11, .recovery
    li    r11, 4
    bne   r10, r11, .failed
    li    r9, '#'
    bne   r15, r9, .failed
    lw    r9, IRQ_TIMER_PENDING(r8)
    bne   r9, r12, .failed
    report_ok
.stop:
    jal   r0, .stop

    /* r20..r22 are handler scratch. Every entry must have a live source. */
.handler:
    csrr  r20, trap_cause
    li    r21, 0x8000000b
    bne   r20, r21, .failed
    lw    r20, IRQ_TIMER_PENDING(r8)
    lw    r21, IRQ_TIMER_ENABLE(r8)
    and   r22, r20, r21
    addi  r10, r10, 1
    beq   r22, r13, .rx
    beq   r22, r14, .error
    bne   r22, r12, .failed
    ori   r21, r12, IRQ_TIMER
    bne   r20, r21, .failed
    sw    r0, IRQ_TIMER_ENABLE(r8)
    li    r21, -1
    sw    r21, IRQ_TIMER_COMPARE_LO(r8)
    sw    r21, IRQ_TIMER_COMPARE_HI(r8)
    tret
.rx:
    /* Pop immediately before returning to expose a stale RX level. */
    lbu   r15, 0(r5)
    tret
.error:
    lbu   r21, IRQ_UART_STATUS(r5)
    li    r22, (IRQ_UART_TX_READY | IRQ_UART_RX_VALID | IRQ_UART_OVERRUN | IRQ_UART_TX_IDLE)
    bne   r21, r22, .failed
    li    r21, IRQ_UART_OVERRUN
    sb    r21, IRQ_UART_STATUS(r5)
    lbu   r15, 0(r5)
    tret
.failed:
    csrw  interrupt_enable, r0
    li    r3, 'F'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
    jal   r0, .stop
