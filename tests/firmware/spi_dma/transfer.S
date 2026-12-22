    .include "soc.inc"
    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r8, DMA0_BASE
    li    r9, SPI0_BASE
    li    r10, SRAM0_BASE
    li    r11, 320 * 200 * 2

    /* Produce a full RGB565-sized frame at a halfword-aligned offset. */
    li    r3, 0
    li    r4, 0x53
    addi  r5, r10, 2
.fill:
    sb    r4, 0(r5)
    addi  r5, r5, 1
    addi  r4, r4, 37
    addi  r3, r3, 1
    bne   r3, r11, .fill

    /* Send LCD memory-write (command), then change D/C for the pixel stream.
       A control write waits for the preceding byte to finish. */
    li    r3, 1
    sw    r3, 8(r9)
    li    r3, 0x2c
    sb    r3, 0(r9)
    li    r3, 3
    sw    r3, 8(r9)
    addi  r3, r10, 2
    sw    r3, 0(r8)
    sw    r9, 4(r8)
    sw    r11, 8(r8)
    li    r3, 3             /* START | SWAP16 for MSB-first pixels */
    sw    r3, 12(r8)
    li    r3, 1
    /* CPU stores and loads in another SRAM word while DMA advances. */
    li    r5, SRAM0_BASE + SRAM0_SIZE - 8
    li    r4, 0
.poll:
    lw    r6, 12(r8)
    bne   r6, r3, .finished
    addi  r4, r4, 1
    sw    r4, 0(r5)
    lw    r7, 0(r5)
    bne   r7, r4, .failed
    jal   r0, .poll
.finished:
    li    r7, 2
    bne   r6, r7, .failed
    beq   r4, r0, .failed
    lw    r6, 8(r8)
    bne   r6, r0, .failed
    sw    r0, 8(r9)

    /* Restart the same channel at the final SRAM word, targeting UART DATA. */
    addi  r5, r5, 4
    li    r4, 0x0a414d44
    sw    r4, 0(r5)
    sw    r5, 0(r8)
    li    r4, UART0_BASE
    sw    r4, 4(r8)
    li    r4, 4
    sw    r4, 8(r8)
    sw    r3, 12(r8)
.failed:
    jal   r0, .failed
