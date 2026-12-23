/* Check the two ends of SRAM before accepting console input. */
    .include "soc.inc"
    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r5, UART0_BASE
    li    r6, SRAM0_BASE
    li    r7, STACK_TOP
    li    r8, 0x55aa33cc
    li    r9, 0xaa55cc33
    sw    r8, 0(r6)
    sw    r9, -4(r7)
    lw    r3, 0(r6)
    bne   r3, r8, failed
    lw    r3, -4(r7)
    bne   r3, r9, failed

    li    r3, 'O'
    jal   r1, uart_tx_byte
    li    r3, 'K'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
echo:
    lbu   r4, 4(r5)
    andi  r4, r4, 2         /* RX_VALID */
    beq   r4, r0, echo
    lbu   r3, 0(r5)
    li    r4, '?'           /* Repeat the check if the terminal missed boot. */
    beq   r3, r4, _start
    jal   r1, uart_tx_byte
    jal   r0, echo

failed:
    li    r3, '!'
    jal   r1, uart_tx_byte
idle:
    jal   r0, idle
