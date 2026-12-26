    .include "soc.inc"
    .include "access_fault.inc"
    .include "report_ok.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r7, SCRATCH_BASE
    sw    r7, 0(r7)
    la    r20, .handler
    csrw  trap_vector, r20
    fault lw, (INPUTS_BASE - 4), 5
    fault lw, (INPUTS_BASE + INPUTS_SIZE), 5
    fault lb, INPUTS_BASE, 5
    fault lbu, (INPUTS_BASE + 3), 5
    fault lh, INPUTS_BASE, 5
    fault lhu, (INPUTS_BASE + 2), 5
    fault sb, (INPUTS_BASE + 3), 7
    fault sh, (INPUTS_BASE + 2), 7
    fault sw, INPUTS_BASE, 7
    la    r20, .failed
    csrw  trap_vector, r20
    li    r8, INPUTS_BASE
    lw    r9, 0(r8)
    bne   r9, r0, .failed
    report_ok
.stop:
    jal   r0, .stop
.bad_store:
.failed:
    csrw  interrupt_enable, r0
    li    r5, UART0_BASE
    li    r3, 'F'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
    jal   r0, .stop
    fault_handler
