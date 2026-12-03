/* Emit OK only after nested returns, sp restoration, and byte-lane checks. */
    .include "soc.inc"
    .text
    .globl _start
_start:
    li    sp, STACK_TOP
    jal   r1, outer
    li    r4, STACK_TOP
    bne   sp, r4, failed
    addi  r4, r0, 'O'
    bne   r3, r4, failed
    li    r5, UART0_BASE
    jal   r1, putc
    addi  r3, r0, 'K'
    jal   r1, putc
    addi  r3, r0, 10
    jal   r1, putc
failed:
    jal   r0, failed

outer:
    addi  sp, sp, -16
    sw    r1, 12(sp)        /* Last word in SRAM. */
    jal   r1, inner
    lw    r1, 12(sp)
    addi  sp, sp, 16
    ret

inner:
    addi  sp, sp, -16
    sw    r1, 12(sp)
    jal   r1, lanes
    lw    r1, 12(sp)
    addi  sp, sp, 16
    ret

lanes:
    li    r6, SRAM0_BASE
    sw    r0, 0(r6)
    addi  r3, r0, 'O'
    sb    r3, 1(r6)
    li    r4, 0x1234
    sh    r4, 2(r6)
    lw    r7, 0(r6)
    li    r4, 0x12344f00
    bne   r7, r4, failed
    lbu   r3, 1(r6)
    ret

putc:
    lbu   r4, 4(r5)
    andi  r4, r4, 1
    beq   r4, r0, putc
    sb    r3, 0(r5)
    ret
