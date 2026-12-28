include("${CMAKE_CURRENT_LIST_DIR}/../../../../cmake/designs/ArtyCache.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../../../../cmake/flows/Proof.cmake")

block()
    set(dir "${PROJECT_BINARY_DIR}/targets/arty-cache-ddr-proof")
    get_property(source GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.line_cache.SOURCES)
    list(FILTER source INCLUDE REGEX "/line_cache_bridge[.]v$")
    set(properties "${CMAKE_CURRENT_LIST_DIR}/arty_cache_ddr_properties.svh")

    # The proof inspects the real reply ring, including tags behind its head.
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${source}")
    file(READ "${source}" rtl)
    string(REGEX REPLACE "\nendmodule[ \t\r\n]*$" "" body "${rtl}")
    if(body STREQUAL rtl OR body MATCHES "endmodule")
        message(FATAL_ERROR "Expected a single line_cache_bridge module ending in endmodule")
    endif()
    file(
        CONFIGURE
        OUTPUT "${dir}/arty_cache_ddr.sv"
        CONTENT
            "@body@
`include \"arty_cache_ddr_properties.svh\"
endmodule
"
        @ONLY
    )
    file(
        CONFIGURE
        OUTPUT "${dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv -Itests/rtl/arty_cache/ddr \"@dir@/arty_cache_ddr.sv\"
prep -top line_cache_bridge
chformal -lower
opt
select -assert-any t:\$assert
sat -verify -set-assumes -prove-asserts -seq 2 -tempinduct -maxsteps 5 -timeout 45
"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        arty-cache-ddr-proof
        arty_cache.ddr.proof
        "${dir}/run.ys"
        DEPENDS "${source}" "${dir}/arty_cache_ddr.sv" "${properties}"
        COMMENT "Proving ordered DDR stores, refill beats and cache completion"
    )
endblock()
