    .include "soc.inc"
    .include "meter_regs.inc"
    .include "access_fault.inc"
    .include "report_ok.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r7, SCRATCH_BASE
    sw    r7, 0(r7)
    la    r20, .handler
    csrw  trap_vector, r20
    li    r8, INPUTS_BASE
    lw    r9, 0(r8)
    srli  r9, r9, 16
    beq   r9, r0, .absent
    li    r10, METER_SIGNATURE
    bne   r9, r10, .failed
    li    r8, METER_BASE
.wait:
    lw    r9, METER_EPOCH(r8)
    beq   r9, r0, .wait
    li    r10, 1
    bne   r9, r10, .failed
    lw    r11, METER_COUNT(r8)
    beq   r11, r0, .failed

    /* Let another integration tick pass before the rejected accesses.
       Neither may refresh the latched words or commit a younger store. */
    li    r10, 4000
.delay:
    addi  r10, r10, -1
    bne   r10, r0, .delay
    fault sw, METER_BASE, 7
    fault lbu, METER_BASE, 5
    lw    r10, METER_COUNT(r8)
    bne   r10, r11, .failed

    /* Constant scan fixture. Compare both raw sums with the tick count. */
    lw    r9, METER_EPOCH(r8)
    li    r10, 1
    bne   r9, r10, .failed
    lw    r12, METER_COUNT(r8)
    bgeu  r11, r12, .failed
    li    r9, (3500 * 512)
    mul   r9, r9, r12
    lw    r10, METER_BOARD_LO(r8)
    bne   r9, r10, .failed
    li    r9, (1360 * 256)
    mul   r9, r9, r12
    lw    r10, METER_CORE_LO(r8)
    bne   r9, r10, .failed
    lw    r10, METER_BOARD_HI(r8)
    bne   r10, r0, .failed
    lw    r10, METER_CORE_HI(r8)
    bne   r10, r0, .failed
    report_ok
.stop:
    jal   r0, .stop
.absent:
    fault lw, METER_BASE, 5
    li    r5, UART0_BASE
    li    r3, 'N'
    jal   r1, uart_tx_byte
    li    r3, 'A'
    jal   r1, uart_tx_byte
    jal   r0, .newline
.bad_store:
.failed:
    li    r5, UART0_BASE
    li    r3, 'F'
    jal   r1, uart_tx_byte
.newline:
    li    r3, 10
    jal   r1, uart_tx_byte
    jal   r0, .stop
    fault_handler
