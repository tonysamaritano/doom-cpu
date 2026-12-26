    .include "soc.inc"
    .include "report_ok.inc"

    /* The same 36-word frame as arty_console_switch.S. */
    .equ BUFFER, SCRATCH_BASE + 16
    .equ FRAME, 144

    .macro snapshot mask, resume
    li    r3, BUFFER
    li    r4, -1
    sw    r4, -4(r3)
    sw    r4, FRAME(r3)
    li    r5, FRAME
1:
    addi  r5, r5, -4
    add   r6, r3, r5
    sw    r4, 0(r6)
    bne   r5, r0, 1b
    li    r4, \mask
    csrw  interrupt_enable, r4
    .irp n,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    li    r\n, (100 * \mask + \n)
    .endr
    jal   r1, up_saveusercontext
\resume:
    bne   r3, r0, .failed
    li    r3, BUFFER
    li    r4, STACK_TOP
    bne   sp, r4, .failed
    .irp n,20,21,22,23,24,25,26,27,28,29,30,31
    li    r4, (100 * \mask + \n)
    bne   r\n, r4, .failed
    .endr
    lw    r4, 0(r3)
    bne   r4, r0, .failed
    la    r5, \resume
    lw    r4, 4(r3)
    bne   r4, r5, .failed
    lw    r4, 128(r3)
    bne   r4, r5, .failed
    lw    r4, 8(r3)
    bne   r4, sp, .failed
    lw    r4, 12(r3)
    bne   r4, r3, .failed
    li    r5, (100 * \mask + 4)
    addi  r6, r3, 16
    addi  r7, r3, 128
2:
    lw    r4, 0(r6)
    bne   r4, r5, .failed
    addi  r5, r5, 1
    addi  r6, r6, 4
    bne   r6, r7, 2b
    li    r5, \mask
    csrr  r4, interrupt_enable
    bne   r4, r5, .failed
    lw    r4, 132(r3)
    bne   r4, r5, .failed
    lw    r4, 136(r3)
    bne   r4, r0, .failed
    lw    r4, 140(r3)
    bne   r4, r0, .failed
    li    r5, -1
    lw    r4, -4(r3)
    bne   r4, r5, .failed
    lw    r4, FRAME(r3)
    bne   r4, r5, .failed
    .endm

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    sp, STACK_TOP
    snapshot 1, .enabled
    snapshot 0, .disabled
    report_ok
.failed:
    jal   r0, .failed
