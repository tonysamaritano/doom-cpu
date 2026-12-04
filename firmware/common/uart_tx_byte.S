    .text
    .globl uart_tx_byte
/* Send the byte in r3. r5 holds the UART base, r4 is scratch. */
uart_tx_byte:
.Lwait:
    lbu   r4, 4(r5)         /* STATUS */
    andi  r4, r4, 1         /* TX_READY */
    beq   r4, r0, .Lwait
    sb    r3, 0(r5)         /* DATA */
    jalr  r0, r1, 0
