include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/flows/Proof.cmake")

block()
    set(dir "${PROJECT_BINARY_DIR}/targets/arty-perf-proof")
    get_property(source GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.arty_perf.SOURCES)
    set(properties "${CMAKE_CURRENT_LIST_DIR}/arty_perf_properties.svh")

    # Inspect both counter banks in the proof copy only.
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${source}")
    file(READ "${source}" rtl)
    string(REGEX REPLACE "\nendmodule[ \t\r\n]*$" "" body "${rtl}")
    if(body STREQUAL rtl OR body MATCHES "endmodule")
        message(FATAL_ERROR "Expected a single arty_perf module ending in endmodule")
    endif()
    file(
        CONFIGURE
        OUTPUT "${dir}/arty_perf.sv"
        CONTENT
            "@body@
`include \"arty_perf_properties.svh\"
endmodule
"
        @ONLY
    )
    file(
        CONFIGURE
        OUTPUT "${dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv -Itests/rtl/arty_perf \"@dir@/arty_perf.sv\"
hierarchy -check -top arty_perf
proc
async2sync
chformal -lower
memory_map
opt
check -assert
select -assert-any t:\$assert
# Start with arbitrary state, check the next edge, then observe the
# registered assertions produced by async2sync.
sat -verify -prove-asserts -seq 3 -timeout 30
"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        arty-perf-proof
        arty_perf.proof
        "${dir}/run.ys"
        DEPENDS "${source}" "${dir}/arty_perf.sv" "${properties}"
        COMMENT "Proving Arty counter increments, wrap and coherent snapshots"
    )
endblock()
