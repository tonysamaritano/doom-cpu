    .section .text.start,"ax",@progbits
    .globl _start
_start:
    /* The linker script selects the image's stack placement. */
    jal   r3, .Lboot
    .long __stack_top
.Lboot:
    lw    sp, 0(r3)
    jal   r1, init_memory
    jal   r1, main
.Lidle:
    jal   r0, .Lidle

    .text
    .globl init_memory
init_memory:
    /* jal puts the address of the following literal table into r3. */
    jal   r3, .Linit
    .long __data_load, __data_start, __data_end, __bss_start, __bss_end
.Linit:
    lw    r4, 0(r3)
    lw    r5, 4(r3)
    lw    r6, 8(r3)
.Lcopy:
    beq   r5, r6, .Lbss
    lbu   r7, 0(r4)
    sb    r7, 0(r5)
    addi  r4, r4, 1
    addi  r5, r5, 1
    jal   r0, .Lcopy
.Lbss:
    lw    r5, 12(r3)
    lw    r6, 16(r3)
.Lclear:
    beq   r5, r6, .Ldone
    sb    r0, 0(r5)
    addi  r5, r5, 1
    jal   r0, .Lclear
.Ldone:
    ret
