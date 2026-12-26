    .include "soc.inc"
    .include "report_ok.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    /* Both ends of the data window and the unused code tail start dirty.
       A reset retains the marker written by the first boot. */
    li    r7, SRAM0_BASE
    lw    r8, 0(r7)
    li    r9, SRAM0_BASE + SRAM0_SIZE - 4
    lw    r10, 0(r9)
    beq   r10, r0, .failed
    li    r11, ROM0_BASE + ROM0_SIZE - 16
    lw    r12, 0(r11)
    bne   r10, r12, .failed
    li    r13, 0x1234
    beq   r8, r13, .warm
    bne   r8, r10, .failed

    /* The decoded instruction and a load must see the same illegal word. */
    la    r3, .trap
    csrw  trap_vector, r3
    jalr  r0, r11, 0
.trap:
    csrr  r3, trap_cause
    li    r4, 2
    bne   r3, r4, .failed
    csrr  r3, trap_pc
    bne   r3, r11, .failed
    csrr  r3, trap_value
    bne   r3, r12, .failed
    sw    r13, 0(r7)
    report_ok
.failed:
    jal   r0, .failed
.warm:
    li    r5, UART0_BASE
    li    r3, 'R'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
    jal   r0, .failed
