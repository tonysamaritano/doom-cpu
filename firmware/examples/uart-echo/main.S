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

    .include "console.inc"
