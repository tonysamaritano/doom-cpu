    .include "soc.inc"
    .include "report_ok.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r5, UART0_BASE
    li    r6, INPUTS_BASE
    jal   r1, .sample
    li    r7, 2
.prompt:
    li    r3, 'P'
    sb    r3, 0(r5)
    li    r3, 'L'
    sb    r3, 0(r5)
    li    r3, 'A'
    sb    r3, 0(r5)
    li    r3, 'Y'
    sb    r3, 0(r5)
    li    r3, 13
    sb    r3, 0(r5)
    li    r3, 10
    sb    r3, 0(r5)
    /* Queue enough bytes to block stores across the end of the prompt. */
    li    r8, IRQ_UART_TX_DEPTH + 3
    li    r3, 'x'
.fill:
    sb    r3, 0(r5)
    addi  r8, r8, -1
    bne   r8, r0, .fill
    li    r8, 12
.read:
    jal   r1, .sample
    addi  r8, r8, -1
    bne   r8, r0, .read
    addi  r7, r7, -1
    bne   r7, r0, .prompt
    li    r3, 10
    sb    r3, 0(r5)
    report_ok
.stop:
    jal   r0, .stop
.sample:
    lw    r3, 0(r6)
    sb    r3, 0(r5)
    srli  r3, r3, 8
    sb    r3, 0(r5)
    ret
