include("${CMAKE_CURRENT_LIST_DIR}/../TransitionProof.cmake")
doom_cpu_add_transition_proof(
    uart
    "Proving UART receive ordering, error precedence and interrupt levels"
    RX_DEPTH=2
    RX_DEPTH=64
)
