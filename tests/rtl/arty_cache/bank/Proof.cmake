include("${CMAKE_CURRENT_LIST_DIR}/../../../../cmake/designs/ArtyCache.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../../../../cmake/flows/Proof.cmake")

block()
    set(dir "${PROJECT_BINARY_DIR}/targets/arty-cache-bank-proof")
    get_property(bank GLOBAL PROPERTY "DOOM_CPU_RTL_BLOCK.arty_cache.SOURCES")
    list(FILTER bank INCLUDE REGEX "/arty_cache_bank[.]v$")
    set(properties "${CMAKE_CURRENT_LIST_DIR}/bank_properties.svh")

    # Expose internal control signals in the proof copy only.
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${bank}")
    file(READ "${bank}" rtl)
    string(REGEX REPLACE "\nendmodule[ \t\r\n]*$" "" body "${rtl}")
    if(body STREQUAL rtl OR body MATCHES "endmodule")
        message(FATAL_ERROR "Expected one arty_cache_bank module ending in endmodule")
    endif()
    file(
        CONFIGURE
        OUTPUT "${dir}/bank.sv"
        CONTENT
            "@body@
`include \"@properties@\"
endmodule
"
        @ONLY
    )

    # Cut only the RAM results. Hit decisions and beat contents may vary
    # arbitrarily. Keep all admission, address, replay and response logic.
    # Two-line banks let even the base case reach replay after cold reset.
    set(prove "")
    foreach(
        config
        IN
        ITEMS "1;0" "1;1" "9;0" "10;1" "7;1"
    )
        list(GET config 0 index_bits)
        list(GET config 1 read_only)
        string(
            APPEND prove
            "design -load unelaborated
chparam -set INDEX_BITS ${index_bits} -set READ_ONLY ${read_only} arty_cache_bank
hierarchy -top arty_cache_bank
proc
select -assert-count 2 w:hit w:beat
cutpoint w:hit w:beat
opt_clean
chformal -lower
opt
select -assert-any t:\$assert
sat -verify -set-assumes -prove-asserts -seq 10 -tempinduct -maxsteps 8 -timeout 45
"
        )
    endforeach()
    file(
        CONFIGURE
        OUTPUT "${dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv \"@dir@/bank.sv\"
design -save unelaborated
@prove@"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        arty-cache-bank-proof
        arty_cache.bank.proof
        "${dir}/run.ys"
        DEPENDS "${bank}" "${dir}/bank.sv" "${properties}"
        COMMENT "Proving Arty cache bank request ownership, ordered replies and reset"
    )
endblock()
