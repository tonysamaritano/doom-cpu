include("${CMAKE_CURRENT_LIST_DIR}/../TransitionProof.cmake")
doom_cpu_add_transition_proof(
    indexed_scanout
    "Proving bounded snapshot ownership even with a stopped transmitter"
    PARAMETERS CLOCK_HZ=${CACHED_CPU_HZ}
)
