    .include "soc.inc"
    .section .rodata,"a",@progbits
doom:
    .asciz "DOOM"
    .data
    .p2align 2
    .byte 0
unaligned:
    .byte 0xff, 0x80, 'x', 0, 'y'

    .text
    .globl main
main:
    addi  sp, sp, -16
    sw    r1, 12(sp)
    sw    r20, 8(sp)
    jal   r20, .Lcase
    .long doom, 4
    .long doom + 4, 0
    .long unaligned, 3
    .long 0
.Lcase:
    lw    r3, 0(r20)
    beq   r3, r0, .Lpassed
    jal   r1, measure
    lw    r4, 4(r20)
    bne   r3, r4, .Lfail
    addi  r20, r20, 8
    jal   r0, .Lcase
.Lpassed:
    li    r5, UART0_BASE
    li    r3, 'O'
    jal   r1, uart_tx_byte
    li    r3, 'K'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
    lw    r20, 8(sp)
    lw    r1, 12(sp)
    addi  sp, sp, 16
    ret
.Lfail:
    jal   r0, .Lfail
