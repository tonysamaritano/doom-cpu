    .include "soc.inc"
    .text
    .globl main
main:
    addi  sp, sp, -64
    sw    r1, 60(sp)
    .irp reg,20,21,22,23,24,25,26,27,28,29,30,31
    sw    r\reg, (\reg - 20) * 4(sp)
    addi  r\reg, r0, 1000 + \reg
    .endr

    addi  r3, r0, 19
    addi  r4, r0, 23
    jal   r1, add_twice
    addi  r5, r0, 65
    bne   r3, r5, .Lfail
    li    r5, STACK_TOP - 64
    bne   sp, r5, .Lfail
    .irp reg,20,21,22,23,24,25,26,27,28,29,30,31
    addi  r5, r0, 1000 + \reg
    bne   r\reg, r5, .Lfail
    .endr

    li    r5, UART0_BASE
    addi  r3, r0, 'O'
    jal   r1, uart_tx_byte
    addi  r3, r0, 'K'
    jal   r1, uart_tx_byte
    addi  r3, r0, 10
    jal   r1, uart_tx_byte
    .irp reg,20,21,22,23,24,25,26,27,28,29,30,31
    lw    r\reg, (\reg - 20) * 4(sp)
    .endr
    lw    r1, 60(sp)
    addi  sp, sp, 64
    ret

    .globl rd32i_check_stack
rd32i_check_stack:
    andi  r3, sp, 15
    bne   r3, r0, .Lfail
    /* The LLVM caller must keep its live values across caller-saved clobbers. */
    .irp reg,r3,r4,r5,r6,r7,r8,r9,r10,r11,r12,r13,r14,r15,r16,r17,r18,r19
    addi  \reg, r0, -1
    .endr
    ret

.Lfail:
    jal   r0, .Lfail
