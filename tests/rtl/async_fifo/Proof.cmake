include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/designs/AsyncFifo.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/flows/Proof.cmake")

block()
    set(dir "${PROJECT_BINARY_DIR}/targets/async-fifo-proof")
    get_property(fifo GLOBAL PROPERTY "DOOM_CPU_RTL_BLOCK.async_fifo.SOURCES")
    set(properties "${CMAKE_CURRENT_LIST_DIR}/async_fifo_properties.svh")

    # Give the properties access to the pointers and RAM in the proof copy.
    # Keep the original clock domains intact for Yosys's clk2fflogic pass.
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${fifo}")
    file(READ "${fifo}" rtl)
    string(REGEX REPLACE "\nendmodule[ \t\r\n]*$" "" body "${rtl}")
    if(body STREQUAL rtl OR body MATCHES "endmodule")
        message(FATAL_ERROR "Expected a single async_fifo module ending in endmodule")
    endif()
    file(
        CONFIGURE
        OUTPUT "${dir}/async_fifo.sv"
        CONTENT
            "@body@
`include \"async_fifo_properties.svh\"
endmodule
"
        @ONLY
    )

    set(prove "")
    # Exercise a smaller FIFO and both Arty command paths, including the
    # PRESENT bit in the graphics command.
    foreach(config IN ITEMS "3;64" "4;64" "4;71")
        list(GET config 0 addr_bits)
        list(GET config 1 width)
        string(
            APPEND prove
            "design -load unelaborated
chparam -set ADDR_BITS ${addr_bits} -set WIDTH ${width} async_fifo
prep -top async_fifo
memory_map
opt
clk2fflogic
opt
select -assert-any t:\$assert
sat -verify -set-assumes -prove-asserts -seq 2 -tempinduct -maxsteps 5 -timeout 45
"
        )
    endforeach()
    file(
        CONFIGURE
        OUTPUT "${dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv -Itests/rtl/async_fifo \"@dir@/async_fifo.sv\"
design -save unelaborated
@prove@"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        async-fifo-proof
        async_fifo.proof
        "${dir}/run.ys"
        DEPENDS "${fifo}" "${dir}/async_fifo.sv" "${properties}"
        COMMENT "Proving asynchronous FIFO capacity, ordering and reset safety"
    )
endblock()
