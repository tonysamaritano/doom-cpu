    .include "soc.inc"

    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r4, UART0_BASE
    li    r5, SPI0_BASE
    li    r6, DMA0_BASE
    li    r7, SRAM0_BASE

    /* Stream accesses across different response sources. ROM loads share the
       fetch port, while ROM stores get empty replies. */
    la    r12, .rom_word
    li    r14, 0x12345678
    sw    r14, 4(r7)
    sw    r0, 0(r12)
    lbu   r15, 1(r12)
    lw    r16, 4(r7)
    lbu   r17, 3(r12)
    lw    r19, 4(r4)
    li    r20, 0x9a
    bne   r15, r20, .failed
    bne   r16, r14, .failed
    li    r20, 0x7f
    bne   r17, r20, .failed
    li    r20, 1
    bne   r19, r20, .failed

    li    r8, 'D'
    sb    r8, 0(r7)
    sw    r7, 0(r6)
    sw    r4, 4(r6)
    li    r8, 1
    sw    r8, 8(r6)

    /* Fill both the shifter and the holding register. The next DMA byte
       must wait for UART space while it owns the shared serial port. */
    li    r9, 'A'
    sb    r9, 0(r4)
    li    r9, 'B'
    sb    r9, 0(r4)
    sw    r8, 12(r6)
    /* Give DMA time to read its one SRAM word and offer the byte. */
    .rept 4
    addi  r0, r0, 0
    .endr

    lw    r9, 4(r5)         /* Even this SPI status read waits behind the offer. */
    lw    r9, 12(r6)
    li    r10, 2            /* DONE means the UART accepted D. */
    li    r8, 'C'
    beq   r9, r10, .report
.failed:
    li    r8, '?'
.report:
    sb    r8, 0(r4)
    li    r8, 10
    sb    r8, 0(r4)
.idle:
    jal   r0, .idle

    .p2align 2
.rom_word:
    .long 0x7f569a23
