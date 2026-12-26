    .include "soc.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    sp, STACK_TOP
    li    r3, 'U'
    jal   r1, up_lowputc
    li    r3, 'A'
    jal   r1, up_putc
    /* A zero count must not dereference a string. */
    li    r3, -1
    li    r4, 0
    jal   r1, up_nputs
    la    r3, .bounded
    li    r4, 2
    jal   r1, up_nputs
    la    r3, .terminated
    li    r4, -1
    jal   r1, up_nputs
    li    r3, 10
    jal   r1, up_putc
.stop:
    jal   r0, .stop

    .section .rodata,"a",@progbits
.bounded:
    .asciz "RT!"
.terminated:
    .asciz "OK"
    .asciz "!"
    .balign 4
