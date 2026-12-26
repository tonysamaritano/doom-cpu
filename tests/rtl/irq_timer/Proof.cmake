include("${CMAKE_CURRENT_LIST_DIR}/../TransitionProof.cmake")
doom_cpu_add_transition_proof(
    irq_timer
    "Proving timer carry, compare commits, interrupt levels and MMIO responses"
    SOURCE_COUNT=1
    SOURCE_COUNT=31
)
