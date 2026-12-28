include("${CMAKE_CURRENT_LIST_DIR}/../TransitionProof.cmake")
doom_cpu_add_transition_proof(
    perf_counters
    "Proving Arty counter increments, wrap and coherent snapshots"
    NAME arty_perf
)
