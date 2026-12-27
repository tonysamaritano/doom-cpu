include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/CachedTiming.cmake")

block()
    # STATUS is the second word. RTL uses bit indices, software uses masks.
    set(bits
        TX_READY
        RX_VALID
        OVERRUN
        FRAMING
        TX_IDLE
    )
    set(fields STATUS=4)
    set(c_header "#pragma once\n")
    set(rtl_header "")
    foreach(name IN LISTS bits)
        list(FIND bits "${name}" bit)
        math(EXPR mask "1 << ${bit}")
        list(APPEND fields "${name}=${mask}")
        string(APPEND c_header "#define UART_${name} ${mask}\n")
        string(APPEND rtl_header "localparam integer ${name}_BIT = ${bit};\n")
    endforeach()
    list(LENGTH bits count)
    string(APPEND rtl_header "localparam integer STATUS_BITS = ${count};\n")
    set_property(GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.uart.STATUS "${fields}")
    set(headers "")
    if(NOT CMAKE_SCRIPT_MODE_FILE)
        set(dir "${PROJECT_BINARY_DIR}/targets/uart")
        file(CONFIGURE OUTPUT "${dir}/uart_status.h" CONTENT "@c_header@" @ONLY)
        file(CONFIGURE OUTPUT "${dir}/uart_status.vh" CONTENT "@rtl_header@" @ONLY)
        set(headers HEADERS "${dir}/uart_status.vh" INCLUDE_DIRS "${dir}")
    endif()
    doom_cpu_add_rtl_block(
        NAME uart
        SOURCES
            "../../rtl/peripherals/uart/uart_byte_queue.v"
            "../../rtl/peripherals/uart/uart.v"
            ${headers}
    )
endblock()
doom_cpu_add_design(NAME uart ROOT uart TOP uart HDL verilog-2005 SIM_TESTS "../../tests/rtl/uart")
doom_cpu_add_design_config(DESIGN uart NAME default)
doom_cpu_add_design_config(DESIGN uart NAME buffered PARAMETERS RX_DEPTH=${CACHED_CONSOLE_RX_DEPTH})
block()
    set(rx RX_DEPTH=${CACHED_CONSOLE_RX_DEPTH} RX_TRIGGER=${CACHED_CONSOLE_RX_TRIGGER})
    doom_cpu_add_design_config(DESIGN uart NAME batched PARAMETERS ${rx})
    doom_cpu_add_design_config(
        DESIGN uart
        NAME duplex
        PARAMETERS ${rx} TX_DEPTH=${CACHED_CONSOLE_TX_DEPTH} TX_TRIGGER=${CACHED_CONSOLE_TX_TRIGGER}
    )
endblock()
