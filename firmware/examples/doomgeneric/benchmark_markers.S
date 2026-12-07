    .text

    /* The harness observes these instruction addresses at retirement. */
    .globl benchmark_frame_ready
    .type benchmark_frame_ready,@function
benchmark_frame_ready:
    ret
    .size benchmark_frame_ready, . - benchmark_frame_ready

    .globl benchmark_complete
    .type benchmark_complete,@function
benchmark_complete:
    jal   r0, benchmark_complete
    .size benchmark_complete, . - benchmark_complete

    .globl benchmark_failed
    .type benchmark_failed,@function
benchmark_failed:
    jal   r0, benchmark_failed
    .size benchmark_failed, . - benchmark_failed
