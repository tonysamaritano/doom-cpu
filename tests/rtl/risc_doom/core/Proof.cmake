# Use the same core configuration as simulation. The proofs run on demand.
function(doom_cpu_add_core_proof target config)
    doom_cpu_resolve_design(risc_doom_core "${config}" core)
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(proof_dir "${PROJECT_BINARY_DIR}/targets/${target}")
    set(sources "")
    foreach(source IN LISTS core_SOURCES)
        string(APPEND sources " \"${source}\"")
    endforeach()
    set(options "")
    foreach(define IN LISTS core_DEFINES)
        string(APPEND options " -D${define}")
    endforeach()
    foreach(dir IN LISTS core_INCLUDE_DIRS)
        # Yosys keeps quotes in -I values. Resolve from the proof's working
        # directory so spaces in the checkout path never enter the argument.
        file(RELATIVE_PATH include_dir "${PROJECT_SOURCE_DIR}" "${dir}")
        string(APPEND options " -I${include_dir}")
    endforeach()
    if(config STREQUAL "rd32im")
        set(prove_decode "script tests/rtl/risc_doom/core/prove_m_decode.ys\n")
    endif()
    file(CONFIGURE OUTPUT "${proof_dir}/run.ys" CONTENT
        "read_verilog -formal -sv -DRISC_DOOM_CORE_FORMAL -Itests/rtl/risc_doom/core @options@ @sources@
@prove_decode@script tests/rtl/risc_doom/core/prove.ys
" @ONLY)
    add_custom_target("${target}"
        COMMAND "${INSTALL_DIR}/bin/yosys" -Q -T -q -l "${proof_dir}/proof.log" "${proof_dir}/run.ys"
        WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}"
        DEPENDS yosys
        COMMENT "Proving in-order pipeline control and trap invariants"
        VERBATIM)
endfunction()

doom_cpu_add_core_proof(risc-doom-core-proof default)
doom_cpu_add_core_proof(risc-doom-core-rd32im-proof rd32im)
