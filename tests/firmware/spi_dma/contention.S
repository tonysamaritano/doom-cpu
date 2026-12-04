    .include "soc.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li r4, UART0_BASE
    li r5, SPI0_BASE
    li r6, DMA0_BASE
    li r7, SRAM0_BASE
    li r8, 'D'
    sb r8, 0(r7)
    sw r7, 0(r6)
    sw r4, 4(r6)
    li r8, 1
    sw r8, 8(r6)

    /* Fill both the shifter and the holding register. The next DMA byte
       must wait for UART space while it owns the shared serial port. */
    li r9, 'A'
    sb r9, 0(r4)
    li r9, 'B'
    sb r9, 0(r4)
    sw r8, 12(r6)
    /* Give DMA time to read its one SRAM word and offer the byte. */
    .rept 4
    addi r0, r0, 0
    .endr

    lw r9, 4(r5)        /* Even this SPI status read waits behind the offer. */
    lw r9, 12(r6)
    li r10, 2           /* DONE means the UART accepted D. */
    li r8, 'C'
    beq r9, r10, .report
    li r8, '?'
.report:
    sb r8, 0(r4)
    li r8, 10
    sb r8, 0(r4)
.idle:
    jal r0, .idle
