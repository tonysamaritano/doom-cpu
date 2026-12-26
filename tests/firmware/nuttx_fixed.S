    /* Exactly 24 foreground instructions per iteration. Only the
       caller-supplied trip count differs between warmup and measurement. */
    .text
    .globl fixed_work
    .globl bench_begin
    .globl bench_end
fixed_work:
bench_begin:
    addi r0, r0, 0
1:
    .rept 22
    addi r0, r0, 0
    .endr
    addi r3, r3, -1
    bne r3, r0, 1b
bench_end:
    ret
