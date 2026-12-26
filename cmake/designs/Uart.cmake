include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/CachedTiming.cmake")

doom_cpu_add_rtl_block(
    NAME uart
    SOURCES "../../rtl/peripherals/uart/uart_byte_queue.v" "../../rtl/peripherals/uart/uart.v"
)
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
