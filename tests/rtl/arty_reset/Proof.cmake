include("${CMAKE_CURRENT_LIST_DIR}/../TransitionProof.cmake")
doom_cpu_add_transition_proof(
    arty_flash_startup
    "Proving flash clock handover, reset copies and immediate deselection"
    INDUCT
    COPIES=5
    COPIES=6
)
