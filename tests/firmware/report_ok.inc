    /* The fixture must save its return address before reporting success. */
    .macro report_ok
    li    r5, UART0_BASE
    li    r3, 'O'
    jal   r1, uart_tx_byte
    li    r3, 'K'
    jal   r1, uart_tx_byte
    li    r3, 10
    jal   r1, uart_tx_byte
    .endm
