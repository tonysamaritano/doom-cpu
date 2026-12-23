/* Exercise the 64 KiB SRAM and the RD32IMD datapaths before replying. */
    .include "soc.inc"
    .section .text.start,"ax",@progbits
    .globl _start
_start:
    li    r5, UART0_BASE
    li    r6, SRAM0_BASE
    li    r7, STACK_TOP
    li    r8, SRAM0_SIZE / 4

    /* Write all four quarters before reading any to expose aliased banks. */
fill:
    sw    r6, 0(r6)
    add   r6, r6, r8
    bne   r6, r7, fill
    li    r6, SRAM0_BASE
check:
    lw    r3, 0(r6)
    bne   r3, r6, failed
    add   r6, r6, r8
    bne   r6, r7, check

    /* Select byte lane 1 of the last SRAM word, then pack the spot index. */
    li    r9, 0xaa55cc33
    sw    r9, -4(r7)
    li    r8, -3
    li    r4, 0xcc
    d.lbux r3, r7, r8
    bne   r3, r4, failed
    li    r4, 0xcea
    d.spot r3, r9
    bne   r3, r4, failed

    li    r8, 7
    li    r9, -9
    li    r4, -63
    mul   r3, r8, r9
    bne   r3, r4, failed
    div   r3, r3, r8
    bne   r3, r9, failed

    /* Signed 16.16 arithmetic, 1.5 * 2 = 3 and 3 / 2 = 1.5. */
    li    r8, 0x18000
    li    r9, 0x20000
    li    r4, 0x30000
    d.fixmul r3, r8, r9
    bne   r3, r4, failed
    d.fixdiv r3, r3, r9
    bne   r3, r8, failed

    .include "console.inc"
