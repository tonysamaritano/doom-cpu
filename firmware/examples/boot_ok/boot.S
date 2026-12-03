/* RISC-DOOM reset ROM. Send "OK\n" over the UART, then idle. */
    .text
    .globl _start
_start:
    lui   r5, 0x40000       /* UART base = 0x40000000 */
    addi  r3, r0, 'O'
    jal   r1, putc
    addi  r3, r0, 'K'
    jal   r1, putc
    addi  r3, r0, 10        /* LF */
    jal   r1, putc

idle:
    jal   r0, idle

/* Send the byte in r3. r5 holds the UART base, r4 is scratch. */
putc:
    lbu   r4, 4(r5)         /* STATUS */
    andi  r4, r4, 1         /* TX_READY */
    beq   r4, r0, putc
    sb    r3, 0(r5)         /* DATA */
    jalr  r0, r1, 0
