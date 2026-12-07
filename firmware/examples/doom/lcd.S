    .include "soc.inc"

    .equ SPI_CONTROL, 8
    .equ DMA_COMMAND, 12
    .equ DMA_WAIT, 16
    .equ DMA_START_SWAP, 3
    .equ DMA_ACK, 4

    .section .bss.lcd_result,"aw",@nobits
    .p2align 2
.Ldma_result:
    .space 4

    .text
    .globl lcd_init
lcd_init:
    la r5, .Llcd_trap
    csrw trap_vector, r5
    li r5, 1
    csrw interrupt_enable, r5
    ret

    .globl lcd_begin
/* r3 = RGB565 buffer, r4 = byte count. The caller joins before reuse. */
lcd_begin:
    la r5, .Ldma_result
    sw r0, 0(r5)
    li r5, SPI0_BASE
    li r6, DMA0_BASE
    li r7, 1
    sw r7, SPI_CONTROL(r5)
    li r8, 0x2c
    sb r8, 0(r5)
    li r8, 3
    sw r8, SPI_CONTROL(r5)
    sw r3, 0(r6)
    sw r5, 4(r6)
    sw r4, 8(r6)
    li r8, DMA_START_SWAP
    sw r8, DMA_COMMAND(r6)
    ret

    .globl lcd_finish
/* Join DMA and return the status saved by the interrupt handler. */
lcd_finish:
    li r5, DMA0_BASE
    /* WAIT completes even if the handler already acknowledged the result.
       If DMA signals during WAIT, entry follows retirement of this load. */
    lw r0, DMA_WAIT(r5)
    li r5, SPI0_BASE
    /* CONTROL waits until the last serial bit leaves the shifter. */
    sw r0, SPI_CONTROL(r5)
    la r5, .Ldma_result
    lw r3, 0(r5)
    ret

.Llcd_trap:
    addi sp, sp, -16
    sw r5, 0(sp)
    sw r6, 4(sp)
    sw r7, 8(sp)
    csrr r5, trap_cause
    li r6, 0x8000000b
    bne r5, r6, .Lfault
    li r5, DMA0_BASE
    lw r6, DMA_COMMAND(r5)
    la r7, .Ldma_result
    sw r6, 0(r7)
    li r6, DMA_ACK
    sb r6, DMA_COMMAND(r5)
    lw r7, 8(sp)
    lw r6, 4(sp)
    lw r5, 0(sp)
    addi sp, sp, 16
    tret

.Lfault:
    /* Fault while trap-active to halt with the original trap CSRs intact. */
    .long 0
