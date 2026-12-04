    .include "soc.inc"

    .data
    .p2align 2
values:
    .long 0x01020304, 0x10203040
empty_values:
    .long 0
    /* These nonzero words also catch a sum that keeps reading past the zero. */
wrapping_values:
    .long -1, 4, 0

    .bss
    .p2align 2
sum_result:
    .space 4

    .text
    .globl main
main:
    addi  sp, sp, -16
    sw    r20, 4(sp)
    sw    r21, 8(sp)
    sw    r1, 12(sp)
    jal   r20, .Lsetup
    .long sum_result
    .long values, 0x11223344
    .long empty_values, 0
    .long wrapping_values, 3
    .long 0
.Lsetup:
    lw    r21, 0(r20)
    addi  r20, r20, 4
.Lcheck:
    lw    r3, 0(r20)
    beq   r3, r0, .Lsuccess
    /* Require a new store even when the expected result is zero. */
    addi  r5, r0, -1
    sw    r5, 0(r21)
    addi  r4, r21, 0
    jal   r1, sum_to_sram
    lw    r4, 0(r21)
    lw    r5, 4(r20)
    bne   r4, r5, .Lfail
    addi  r20, r20, 8
    jal   r0, .Lcheck

.Lsuccess:
    li    r5, UART0_BASE
    addi  r3, r0, 'O'
    jal   r1, uart_tx_byte
    addi  r3, r0, 'K'
    jal   r1, uart_tx_byte
    addi  r3, r0, 10
    jal   r1, uart_tx_byte
    lw    r20, 4(sp)
    lw    r21, 8(sp)
    lw    r1, 12(sp)
    addi  sp, sp, 16
    ret
.Lfail:
    jal   r0, .Lfail
