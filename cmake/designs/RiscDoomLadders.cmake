include("${CMAKE_CURRENT_LIST_DIR}/../CoreLadders.cmake")

doom_cpu_add_core_ladder(
    history
    BASE
    rd32imd
    START
    fetch=serial
    forwarding=none
    load_bypass=registered
    lsu_offer=registered
    redirect_offer=next-cycle
    multiplier=radix2
    data_outstanding=1
    branch_predict=none
    icache_index_bits=0
    COMMIT
    1698018
    STEP
    fetch
    fetch=pipelined
    COMMIT
    880d1d6
    STEP
    forwarding
    forwarding=full
    COMMIT
    82ea364
    STEP
    load-bypass
    load_bypass=response-edge
    COMMIT
    0cddf29
    STEP
    lsu-offer
    lsu_offer=issue-edge
    COMMIT
    ed54da0
    STEP
    redirect
    redirect_offer=same-edge
    COMMIT
    3a9d71e
    STEP
    booth
    multiplier=booth4
    COMMIT
    47c8648
    STEP
    outstanding
    data_outstanding=2
    COMMIT
    1cf33f8
    STEP
    predict
    branch_predict=backward
    COMMIT
    cb89aaf
    BRANCH
    icache
    icache_index_bits=9
    COMMIT
    255dd16
)

# Match the starting pipeline across the three instruction sets for the
# physical comparison. RD32IMD already has a profile at that rung.
get_property(history_rungs GLOBAL PROPERTY DOOM_CPU_CORE_LADDERS.history.RUNGS)
list(GET history_rungs 0 history_start)
get_property(early_pipeline GLOBAL PROPERTY "DOOM_CPU_CORE_LADDERS.history.${history_start}.DELTA")
foreach(isa IN ITEMS rd32i rd32im)
    doom_cpu_add_derived_core_profile(${isa}-history-0-base ${isa} MICROARCH ${early_pipeline})
endforeach()
