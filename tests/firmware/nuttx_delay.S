    .include "soc.inc"
    .include "report_ok.inc"

    /* With interrupts disabled, all requests fit in one low-word interval.
       Bound the overhead independently of the requested delay. */
    .macro delay us
    li    r3, \us
    lw    r21, IRQ_TIMER_COUNT_LO(r20)
    jal   r1, up_udelay
    lw    r22, IRQ_TIMER_COUNT_LO(r20)
    sub   r22, r22, r21
    li    r23, ((IRQ_TIMER_HZ * \us + 999999) / 1000000)
    bltu  r22, r23, .failed
    sub   r22, r22, r23
    li    r23, 15000
    bltu  r23, r22, .failed
    .endm

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    sp, STACK_TOP
    li    r20, IRQ_TIMER_BASE
    delay 0
    delay 1
    delay 10
    delay 100
    delay 1000
    delay 10000
    report_ok
.failed:
    jal   r0, .failed
