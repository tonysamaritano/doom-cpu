    .include "soc.inc"
    .include "report_ok.inc"
    .text
    .globl main
main:
    addi  sp, sp, -16
    sw    r1, 12(sp)

    addi  r3, r0, 19
    addi  r4, r0, 23
    jal   r1, rd32i_add
    addi  r5, r0, 42
    bne   r3, r5, .Lfail

    /* 0xffffffff + 2 wraps to 1 in i32 arithmetic. */
    addi  r3, r0, -1
    addi  r4, r0, 2
    jal   r1, rd32i_add
    addi  r5, r0, 1
    bne   r3, r5, .Lfail

    report_ok
    lw    r1, 12(sp)
    addi  sp, sp, 16
    ret

.Lfail:
    jal   r0, .Lfail
