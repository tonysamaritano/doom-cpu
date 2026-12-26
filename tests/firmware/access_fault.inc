    /* Each bad access must trap before a younger store reaches SRAM.
       Falling through, clobbering the load destination or changing the
       sentinel all fail independently.
       r7 holds both the sentinel address and its original value. */
    .macro fault op, address, cause
    li    r14, -1
    li    r16, \cause
    li    r17, \address
    la    r18, .access\@
.access\@:
    \op   r14, 0(r17)
    sw    r0, 0(r7)
    jal   r0, .failed
    lw    r20, 0(r7)
    bne   r20, r7, .bad_store
    li    r20, -1
    bne   r14, r20, .failed
    .endm

    .macro texel_faults base
    fault lw, \base, 5             /* DEST is write-only. */
    fault sb, (\base + 0x1c), 7    /* STATUS requires a full word. */
    .endm

    .macro fault_handler
.handler:
    csrr  r20, trap_cause
    bne   r20, r16, .failed
    csrr  r20, trap_value
    bne   r20, r17, .failed
    csrr  r20, trap_pc
    bne   r20, r18, .failed
    addi  r20, r20, 12             /* Skip the access, store and failure jump. */
    csrw  trap_pc, r20
    tret
    .endm
