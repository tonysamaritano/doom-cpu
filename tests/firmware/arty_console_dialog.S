    .include "soc.inc"
    .include "report_ok.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r5, UART0_BASE
    /* Keep an early byte sent as soon as the ROM hands off. */
    jal   r1, .read
    jal   r1, uart_tx_byte
    li    r6, 2
.prompt:
    li    r3, '>'
    jal   r1, uart_tx_byte
    li    r3, '>'
    jal   r1, uart_tx_byte
    li    r3, 32
    jal   r1, uart_tx_byte
    li    r7, 256
.echo:
    jal   r1, .read
    jal   r1, uart_tx_byte
    addi  r7, r7, -1
    bne   r7, r0, .echo
    addi  r6, r6, -1
    bne   r6, r0, .prompt
    li    r3, 10
    jal   r1, uart_tx_byte
    report_ok
.stop:
    jal   r0, .stop
.read:
    lbu   r4, IRQ_UART_STATUS(r5)
    andi  r3, r4, (IRQ_UART_FRAMING | IRQ_UART_OVERRUN)
    bne   r3, r0, .error
    andi  r4, r4, IRQ_UART_RX_VALID
    beq   r4, r0, .read
    lbu   r3, 0(r5)
    ret
.error:
    /* Only a framing error with an empty FIFO may request a retry. */
    andi  r4, r4, IRQ_UART_RX_VALID
    bne   r4, r0, .stop
    li    r4, IRQ_UART_FRAMING
    bne   r3, r4, .stop
    sb    r3, IRQ_UART_STATUS(r5)
    addi  r8, r1, 0
    li    r3, '!'
    jal   r1, uart_tx_byte
    addi  r1, r8, 0
    jal   r0, .read
