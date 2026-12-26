    .text
    .globl nx_start
nx_start:
    /* The early vector must preserve this fault and halt the core. */
    li    r3, -4
    lw    r4, 0(r3)
.unexpected:
    jal   r0, .unexpected
