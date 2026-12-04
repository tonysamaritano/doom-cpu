    .include "soc.inc"
    .text
    .globl lcd_present
/* r3 = RGB565 buffer, r4 = byte count. Return DMA status. */
lcd_present:
    li r5, SPI0_BASE
    li r6, DMA0_BASE
    li r7, 1
    sw r7, 8(r5)
    li r8, 0x2c
    sb r8, 0(r5)
    li r8, 3
    sw r8, 8(r5)
    sw r3, 0(r6)
    sw r5, 4(r6)
    sw r4, 8(r6)
    sw r8, 12(r6)
.wait:
    lw r3, 12(r6)
    beq r3, r7, .wait
    /* CONTROL waits until the last serial bit leaves the shifter. */
    sw r0, 8(r5)
    ret
