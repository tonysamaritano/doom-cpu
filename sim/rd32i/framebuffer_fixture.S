    .text
    .equ SRAM0_BASE, 0x10000000
    .equ UART0_BASE, 0x40000000

    /* Two RGB565 pixels per row, with a six-byte stride from SRAM0 + 2. */
    li    r3, SRAM0_BASE
    li    r4, 0xf800        /* Red */
    sh    r4, 2(r3)
    li    r4, 0x07e0        /* Green */
    sh    r4, 4(r3)
    li    r4, 0x1234        /* Row padding */
    sh    r4, 6(r3)
    li    r4, 0x001f        /* Blue */
    sh    r4, 8(r3)
    li    r4, 0xffff        /* White */
    sh    r4, 10(r3)

    /* Send a similar line, the exact stop line, and a byte after the stop. */
    li    r3, UART0_BASE
    addi  r4, r0, 'R'
    sb    r4, 0(r3)
    addi  r4, r0, '!'
    sb    r4, 0(r3)
    addi  r4, r0, 10
    sb    r4, 0(r3)
    addi  r4, r0, 'R'
    sb    r4, 0(r3)
    addi  r4, r0, 10
    sb    r4, 0(r3)
    addi  r4, r0, 'X'
    sb    r4, 0(r3)
.Lidle:
    jal   r0, .Lidle
