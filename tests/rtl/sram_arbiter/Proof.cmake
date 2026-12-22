block()
    doom_cpu_resolve_design(sram_arbiter default arbiter)
    set(proof_dir "${PROJECT_BINARY_DIR}/targets/sram-arbiter-proof")
    set(properties "${CMAKE_CURRENT_LIST_DIR}/sram_arbiter_properties.sv")
    string(JOIN "\" \"" sources ${arbiter_SOURCES})
    set(prove "")
    foreach(requesters IN ITEMS 1 2 3 5)
        string(
            APPEND prove
            "design -load unelaborated
chparam -set REQUESTERS ${requesters} sram_arbiter_properties
prep -top sram_arbiter_properties -flatten
async2sync
chformal -lower
sat -verify -prove-asserts -seq 2 -tempinduct -maxsteps 5 -timeout 45
"
        )
    endforeach()
    file(
        CONFIGURE
        OUTPUT "${proof_dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv \"@sources@\" \"@properties@\"
design -save unelaborated
@prove@"
        @ONLY
    )

    doom_cpu_add_yosys_proof(
        sram-arbiter-proof
        sram_arbiter.proof
        "${proof_dir}/run.ys"
        DEPENDS ${arbiter_SOURCES} ${arbiter_HEADERS} "${properties}"
        COMMENT "Proving SRAM priority, grant independence and response ownership"
    )
endblock()
