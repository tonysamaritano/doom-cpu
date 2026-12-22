    .include "soc.inc"
    .section .rodata,"a",@progbits
message:
    .asciz "OK\n"
    .data
counter:
    .byte 7
    .bss
scratch:
    .space 3

    .text
    .globl main
main:
    addi  sp, sp, -16
    sw    r1, 12(sp)
    jal   r8, .Lcheck
    .long counter, scratch, message
.Lcheck:
    lw    r9, 0(r8)
    lw    r10, 4(r8)
    lbu   r3, 0(r9)
    addi  r4, r0, 7
    bne   r3, r4, .Lfail
    lbu   r3, 2(r10)
    bne   r3, r0, .Lfail

    /* Make both checks independent of simulator power-on values. */
    addi  r4, r4, 1
    sb    r4, 0(r9)
    sb    r4, 2(r10)
    sw    r8, 8(sp)
    jal   r1, init_memory
    lw    r8, 8(sp)
    lw    r9, 0(r8)
    lw    r10, 4(r8)
    lbu   r3, 0(r9)
    addi  r4, r0, 7
    bne   r3, r4, .Lfail
    lbu   r3, 2(r10)
    bne   r3, r0, .Lfail

    lw    r8, 8(r8)
    sb    r0, 0(r8)         /* An attempted store must leave the ROM intact. */
    li    r5, UART0_BASE
.Lprint:
    lbu   r3, 0(r8)
    beq   r3, r0, .Lreturn
    jal   r1, uart_tx_byte
    addi  r8, r8, 1
    jal   r0, .Lprint
.Lreturn:
    lw    r1, 12(sp)
    addi  sp, sp, 16
    ret
.Lfail:
    jal   r0, .Lfail
