/* Enter after a successful self-test with the UART base in r5. */
    li    r3, 'O'
    jal   r1, uart_tx_byte
    li    r3, 'K'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
echo:
    lbu   r4, 4(r5)
    andi  r4, r4, 2         /* RX_VALID */
    beq   r4, r0, echo
    lbu   r3, 0(r5)
    li    r4, '?'           /* Repeat the check if the terminal missed boot. */
    beq   r3, r4, _start
    jal   r1, uart_tx_byte
    jal   r0, echo

failed:
    li    r3, '!'
    jal   r1, uart_tx_byte
idle:
    jal   r0, idle
