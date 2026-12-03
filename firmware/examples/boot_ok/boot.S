/* RISC-DOOM reset ROM. Send "OK\n" over the UART, then idle. */
    .include "soc.inc"
    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r5, UART0_BASE
    addi  r3, r0, 'O'
    jal   r1, putc
    addi  r3, r0, 'K'
    jal   r1, putc
    addi  r3, r0, 10        /* LF */
    jal   r1, putc

idle:
    jal   r0, idle
