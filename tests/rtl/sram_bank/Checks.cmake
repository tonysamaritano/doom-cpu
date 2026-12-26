block()
    include("${CMAKE_CURRENT_LIST_DIR}/Design.cmake")
    set(checks "")
    foreach(words IN LISTS bank_sizes)
        doom_cpu_add_simulation(nangate-sram-${words}-sim DESIGN nangate_sram CONFIG words-${words})
        string(
            APPEND checks
            "design -load banks
chparam -set WORDS ${words} sram
prep -top sram -flatten
async2sync
chformal -lower
opt -full
check -assert
sat -verify -set-assumes -prove-asserts -seq 2 -tempinduct -maxsteps 5 -timeout 90
"
        )
    endforeach()
    set(proof "${PROJECT_BINARY_DIR}/targets/nangate-sram-proof/run.ys")
    set(model "${CMAKE_CURRENT_LIST_DIR}/pins.sv")
    file(
        CONFIGURE
        OUTPUT "${proof}"
        CONTENT
            [[
read_verilog -formal -sv -DSRAM_BANK_FORMAL -Itests/rtl/sram_bank "@bank_binding@" "@model@"
design -save banks
@checks@
]]
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        nangate-sram-proof
        nangate_sram.proof
        "${proof}"
        DEPENDS "${bank_binding}" "${model}" "${CMAKE_CURRENT_LIST_DIR}/bank_properties.svh"
        COMMENT "Proving masked requests and read selection at every SRAM macro"
    )
endblock()
