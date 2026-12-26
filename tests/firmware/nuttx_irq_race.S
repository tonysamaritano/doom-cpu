    /* Enter at successive words to vary the delay by one instruction.
       769..1792 instructions bracket one character at the console rate. */
    .text
    .globl delay_rx_update
delay_rx_update:
    la    r4, .Lslide
    slli  r3, r3, 2
    add   r4, r4, r3
    jalr  r0, r4, 0
.Lslide:
    .rept 1792
    addi  r0, r0, 0
    .endr
    ret
