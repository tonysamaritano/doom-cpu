    /* Visit every direct-mapped instruction index with immutable code.
       The return and the call to sem_post rewarm only their own path. */
    .text
    .p2align 6
    .globl displace_instructions
displace_instructions:
    .rept 1024
    jal r0, 1f
    .p2align 6
1:
    .endr
    ret
