    .include "soc.inc"
    .include "report_ok.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    sp, STACK_TOP
    li    r3, SCRATCH_BASE
    sw    r0, 0(r3)
    li    r4, 0x89abcdef
    addi  r5, r3, 4
    addi  r6, r3, 132
1:
    sw    r4, 0(r5)
    addi  r4, r4, 1
    addi  r5, r5, 4
    bne   r5, r6, 1b
    li    r4, 1
    sw    r4, 132(r3)
    jal   r1, up_dump_register
    report_ok
2:
    jal   r0, 2b
