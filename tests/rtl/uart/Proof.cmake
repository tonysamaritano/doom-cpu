include("${CMAKE_CURRENT_LIST_DIR}/../TransitionProof.cmake")
doom_cpu_add_transition_proof(
    uart
    "Proving UART receive ordering, error precedence and interrupt levels"
    RX_DEPTH=2
    RX_DEPTH=${CACHED_CONSOLE_RX_DEPTH}
    "RX_DEPTH=${CACHED_CONSOLE_RX_DEPTH} -set RX_TRIGGER=${CACHED_CONSOLE_RX_TRIGGER} -set CLKS_PER_BIT=${CACHED_UART_CLKS_PER_BIT}"
)
