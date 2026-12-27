include("${CMAKE_CURRENT_LIST_DIR}/../TransitionProof.cmake")
block()
    set(rx "RX_DEPTH=${CACHED_CONSOLE_RX_DEPTH} -set RX_TRIGGER=${CACHED_CONSOLE_RX_TRIGGER}")
    string(APPEND rx " -set CLKS_PER_BIT=${CACHED_UART_CLKS_PER_BIT}")
    set(tx "TX_DEPTH=${CACHED_CONSOLE_TX_DEPTH} -set TX_TRIGGER=${CACHED_CONSOLE_TX_TRIGGER}")
    doom_cpu_add_transition_proof(
        uart
        "Proving UART queue ordering, error precedence, interrupts and TX drain"
        RX_DEPTH=2
        RX_DEPTH=${CACHED_CONSOLE_RX_DEPTH}
        "${rx}"
        "${rx} -set ${tx}"
        SCOPED_PROPERTIES uart_buffered_properties.svh uart_batched_properties.svh
    )
endblock()
