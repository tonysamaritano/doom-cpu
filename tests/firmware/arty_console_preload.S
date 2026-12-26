    .include "soc.inc"

    /* Simulation only. The host has already placed the image in DDR. */
    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r3, GAME_BASE
    jalr  r0, r3, 0
