# Use the same base-core source list as simulation. The proof runs on demand.
block()
    doom_cpu_resolve_design(risc_doom_core default core)
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(proof_dir "${PROJECT_BINARY_DIR}/targets/risc-doom-core-proof")
    set(sources "")
    foreach(source IN LISTS core_SOURCES)
        string(APPEND sources " \"${source}\"")
    endforeach()
    file(CONFIGURE OUTPUT "${proof_dir}/run.ys" CONTENT
        "read_verilog -formal -sv -DRISC_DOOM_CORE_FORMAL -Itests/rtl/risc_doom/core @sources@
script tests/rtl/risc_doom/core/prove.ys
" @ONLY)
    add_custom_target(risc-doom-core-proof
        COMMAND "${INSTALL_DIR}/bin/yosys" -Q -T -q -l "${proof_dir}/proof.log" "${proof_dir}/run.ys"
        WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}"
        DEPENDS yosys
        COMMENT "Proving in-order pipeline control and trap invariants"
        VERBATIM)
endblock()
