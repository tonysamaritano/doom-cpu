    .include "soc.inc"
    .include "report_ok.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    la    r3, .handler
    csrw  trap_vector, r3
    li    r6, 0x50000000
    li    r7, SRAM0_BASE
    li    r8, 0x12345678
    sw    r8, 0(r7)
    li    r9, 0

    /* Check that the faulting load leaves its destination unchanged. */
    li    r10, -1
    li    r11, 5
    la    r12, .faulting_load
.faulting_load:
    lw    r10, 0(r6)
    li    r3, 1
    bne   r9, r3, .failed
    li    r3, -1
    bne   r10, r3, .failed

    /* Check the SRAM word at the corresponding aligned offset. */
    li    r11, 7
    la    r12, .faulting_store
.faulting_store:
    sw    r10, 0(r6)
    li    r3, 2
    bne   r9, r3, .failed
    lw    r3, 0(r7)
    bne   r3, r8, .failed
    report_ok

.failed:
    jal   r0, .failed

.handler:
    csrr  r20, trap_cause
    bne   r20, r11, .failed
    csrr  r20, trap_value
    bne   r20, r6, .failed
    csrr  r20, trap_pc
    bne   r20, r12, .failed
    addi  r20, r20, 4
    csrw  trap_pc, r20
    addi  r9, r9, 1
    tret
