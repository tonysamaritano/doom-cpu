    .include "soc.inc"
    .include "access_fault.inc"
    .include "report_ok.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r7, SRAM0_BASE
    sw    r7, 0(r7)
    la    r20, .handler
    csrw  trap_vector, r20
    .ifdef TP1_BASE
    texel_faults TP1_BASE
    .else
    texel_faults TP0_BASE
    .endif
    report_ok
    jal   r0, .stop

.failed:
    li    r3, '!'
    jal   r0, .report
.bad_store:
    li    r3, 'S'                 /* A younger store reached SRAM. */
.report:
    li    r5, UART0_BASE
    jal   r1, uart_tx_byte
.stop:
    jal   r0, .stop

    fault_handler
