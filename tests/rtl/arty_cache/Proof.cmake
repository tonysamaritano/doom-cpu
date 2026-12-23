include("${CMAKE_CURRENT_LIST_DIR}/bank/Proof.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ddr/Proof.cmake")

block()
    set(dir "${PROJECT_BINARY_DIR}/targets/arty-cache-proof")
    doom_cpu_resolve_design(arty_cache default model)
    set(sources ${model_SOURCES})
    set(cache ${sources})
    list(FILTER cache INCLUDE REGEX "/arty_cache[.]v$")
    list(REMOVE_ITEM sources "${cache}")
    set(properties "${CMAKE_CURRENT_LIST_DIR}/arbiter_properties.svh")

    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${cache}")
    file(READ "${cache}" rtl)
    string(REGEX REPLACE "\nendmodule[ \t\r\n]*$" "" body "${rtl}")
    if(body STREQUAL rtl OR body MATCHES "endmodule")
        message(FATAL_ERROR "Expected a single arty_cache module ending in endmodule")
    endif()
    file(
        CONFIGURE
        OUTPUT "${dir}/arty_cache.sv"
        CONTENT
            "@body@
`include \"arbiter_properties.svh\"
endmodule
"
        @ONLY
    )

    # Keep the real banks and both ends of the command word. Abstract
    # the memory contents, FIFO availability and DDR completion latency.
    list(APPEND sources "${dir}/arty_cache.sv")
    list(JOIN sources "\" \"" inputs)
    set(prove "")
    foreach(bits IN ITEMS 10 7 1)
        set(d_bits 9)
        if(bits EQUAL 1)
            set(d_bits 1)
        endif()
        string(
            APPEND prove
            "design -load source
chparam -set I_INDEX_BITS ${bits} -set D_INDEX_BITS ${d_bits} arty_cache
hierarchy -check -top arty_cache
select -assert-count 2 t:*arty_cache_tags*
select -assert-count 32 t:*arty_cache_lane*
proc
flatten
select -assert-count 7 w:*.hit w:*.beat w:commands.wr_ready w:commands.rd_data w:ddr.complete
cutpoint w:*.hit w:*.beat w:commands.wr_ready w:commands.rd_data w:ddr.complete
cd arty_cache
connect -set f_tx commands.wr_data
connect -set f_enqueue commands.wr_valid
connect -set f_i_grant instructions.grant
connect -set f_d_grant operands.grant
connect -set f_i_finish instructions.finish
connect -set f_d_finish operands.finish
connect -set f_i_state instructions.state
connect -set f_d_state operands.state
connect -set f_d_younger operands.younger
connect -set f_rx commands.rd_data
connect -set f_rx_valid commands.rd_valid
connect -set f_rx_ready commands.rd_ready
connect -set f_ddr_valid ddr.valid
connect -set f_ddr_ready ddr.ready
connect -set f_rx_store ddr.store
connect -set f_rx_operand ddr.operand
connect -set f_rx_addr ddr.addr
connect -set f_rx_mask ddr.mask
connect -set f_rx_data ddr.data
cd ..
opt_clean
chformal -lower
opt
select -assert-any t:\$assert
sat -verify -set-assumes -prove-asserts -seq 10 -tempinduct -maxsteps 6 -timeout 45
"
        )
    endforeach()
    file(
        CONFIGURE
        OUTPUT "${dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv -Itests/rtl/arty_cache \"@inputs@\"
design -save source
@prove@"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        arty-cache-proof
        arty_cache.proof
        "${dir}/run.ys"
        DEPENDS
            "${cache}"
            ${sources}
            "${properties}"
            arty-cache-bank-proof
            arty-cache-ddr-proof
            async-fifo-proof
        COMMENT "Proving Arty store posting, arbitration and refill ownership"
    )
endblock()
