#include "trap.h"

    .text
    .globl up_exit
up_exit:
    /* The retiring stack may be released by nxtask_exit. */
    csrw  interrupt_enable, r0
    la    sp, __irq_top
    jal   r1, rd32_finish_exit
    la    sp, __irq_top
    li    r3, RD32_RESTORE
    jal   r1, rd32_switch
    /* A return here means the wrong context was restored. */
    .long 0
