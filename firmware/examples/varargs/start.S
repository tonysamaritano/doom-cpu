    .include "soc.inc"

    .text
    .globl main
main:
    addi  sp, sp, -32
    sw    r20, 24(sp)
    sw    r1, 28(sp)
    addi  r20, sp, 0

    /* The two unnamed register arguments sit in r9 and r10. */
    li    r3, 1
    li    r4, 2
    li    r5, 3
    li    r6, 4
    li    r7, 5
    li    r8, 6
    li    r9, 7
    addi  r10, sp, 8

    /* The pointer in r10 and the pointer at 4(sp) refer to stack guards. */
    li    r11, 81
    sw    r11, 8(sp)
    li    r11, 121
    sw    r11, 12(sp)
    li    r11, 9
    sw    r11, 0(sp)
    addi  r11, sp, 12
    sw    r11, 4(sp)
    jal   r1, check_crossing
    bne   sp, r20, .Lfail

    jal   r1, check_c_calls
    bne   sp, r20, .Lfail
    lw    r4, 8(sp)
    li    r5, 81
    bne   r4, r5, .Lfail
    lw    r4, 12(sp)
    li    r5, 121
    bne   r4, r5, .Lfail

    li    r5, UART0_BASE
    li    r3, 'O'
    jal   r1, uart_tx_byte
    li    r3, 'K'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
    lw    r20, 24(sp)
    lw    r1, 28(sp)
    addi  sp, sp, 32
    ret

    .globl expect_word
expect_word:
    bne   r3, r4, .Lfail
    ret
.Lfail:
    jal   r0, .Lfail
