include("${CMAKE_CURRENT_LIST_DIR}/../TransitionProof.cmake")
doom_cpu_add_transition_proof(
    input_levels
    "Proving pin sampling, read permissions and reset cancellation"
)

# One reset edge and ten paired reads, including observation of the last reply.
block()
    set(dir "${PROJECT_BINARY_DIR}/targets/input-phase-proof")
    get_property(timer GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.irq_timer.SOURCES)
    get_property(headers GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.irq_timer.HEADERS)
    get_property(includes GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.irq_timer.INCLUDE_DIRS)
    get_property(pins GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.input_levels.SOURCES)
    set(test "${CMAKE_CURRENT_LIST_DIR}/input_phase.sv")
    file(
        CONFIGURE
        OUTPUT "${dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv -I@includes@ \"@timer@\" \"@pins@\" \"@test@\"
prep -top input_phase -flatten
async2sync
chformal -lower
opt
check -assert
select -assert-any t:\$assert
sat -verify -prove-asserts -seq 13 -timeout 30
"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        input-phase-proof
        input_levels.phase
        "${dir}/run.ys"
        DEPENDS ${timer} ${headers} ${pins} "${test}"
        COMMENT "Checking input phase against the cycle timer"
    )
endblock()
