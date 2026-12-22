    .include "soc.inc"
    .include "report_ok.inc"

    .equ DMA_COMMAND, 12
    .equ DMA_WAIT, 16
    .equ DMA_START, 1
    .equ DMA_BUSY, 1
    .equ DMA_DONE, 2
    .equ DMA_ERROR, 4
    .equ DMA_ACK, 4
    .equ TRANSFER_BYTES, 32
    .equ WORK_ITERATIONS, 512

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    la    r3, .handler
    csrw  trap_vector, r3
    csrr  r3, interrupt_enable
    bne   r3, r0, .failed

    li    r4, DMA0_BASE
    li    r5, SPI0_BASE
    li    r6, SRAM0_BASE
    li    r7, TRANSFER_BYTES
    add   r8, r6, r7
.fill:
    addi  r8, r8, -4
    sw    r8, 0(r8)
    bne   r8, r6, .fill
    sw    r6, 0(r4)
    sw    r5, 4(r4)
    sw    r7, 8(r4)

    li    r8, 0
    li    r9, WORK_ITERATIONS
    li    r10, 0            /* Handler visits. */
    li    r11, 0            /* Foreground checksum. */
    li    r7, -1
    csrw  interrupt_enable, r7
    csrr  r7, interrupt_enable
    li    r3, DMA_START
    bne   r7, r3, .failed
    sw    r3, DMA_COMMAND(r4)

    /* Compute independently of DMA status. The handler must run during this
       loop, and the return must preserve the computation. */
.work:
    addi  r8, r8, 1
    add   r11, r11, r8
    bne   r8, r9, .work
.work_end:
    li    r7, WORK_ITERATIONS * (WORK_ITERATIONS + 1) / 2
    bne   r11, r7, .failed
    li    r7, 1
    bne   r10, r7, .failed
    csrr  r3, interrupt_enable
    bne   r3, r7, .failed
    lw    r3, DMA_COMMAND(r4)
    bne   r3, r0, .failed
    lw    r3, 8(r4)
    bne   r3, r0, .failed
    lw    r3, DMA_WAIT(r4)
    bne   r3, r0, .failed

    /* A rejected transfer leaves a sticky error for WAIT and STATUS. */
    csrw  interrupt_enable, r0
    sw    r0, 0(r4)
    li    r3, DMA_START
    sw    r3, 8(r4)
    sw    r3, DMA_COMMAND(r4)
    lw    r3, DMA_WAIT(r4)
    li    r7, DMA_ERROR
    bne   r3, r7, .failed
    lw    r3, DMA_COMMAND(r4)
    bne   r3, r7, .failed
    li    r3, DMA_ACK
    sb    r3, DMA_COMMAND(r4)
    lw    r3, DMA_WAIT(r4)
    bne   r3, r0, .failed

    /* Start WAIT while busy with IRQs enabled. The returned status must
       retire before the pending IRQ enters the handler. */
    sw    r6, 0(r4)
    li    r7, TRANSFER_BYTES
    sw    r7, 8(r4)
    li    r3, 1
    csrw  interrupt_enable, r3
    li    r3, DMA_START
    sw    r3, DMA_COMMAND(r4)
    lw    r7, DMA_COMMAND(r4)
    li    r3, DMA_BUSY
    bne   r7, r3, .failed
    li    r12, -1
    lw    r12, DMA_WAIT(r4)
.join_resume:
    li    r7, DMA_DONE
    bne   r12, r7, .failed
    li    r7, 2
    bne   r10, r7, .failed
    lw    r3, DMA_WAIT(r4)
    bne   r3, r0, .failed
    report_ok
.done:
    jal   r0, .done

.handler:
    /* The fixture reserves r20-r22 for the handler. */
    csrr  r20, trap_cause
    li    r21, 0x8000000b
    bne   r20, r21, .failed
    csrr  r20, trap_value
    bne   r20, r0, .failed
    csrr  r20, trap_pc
    bne   r10, r0, .join_irq
    la    r21, .work
    la    r22, .work_end
    bltu  r20, r21, .failed
    bgeu  r20, r22, .failed
    jal   r0, .acknowledge
.join_irq:
    li    r21, 1
    bne   r10, r21, .failed
    la    r21, .join_resume
    bne   r20, r21, .failed
    li    r21, DMA_DONE
    bne   r12, r21, .failed
.acknowledge:
    lw    r20, DMA_COMMAND(r4)
    li    r21, DMA_DONE
    bne   r20, r21, .failed
    li    r21, DMA_ACK
    sb    r21, DMA_COMMAND(r4)
    addi  r10, r10, 1
    tret

.failed:
    jal   r0, .failed
