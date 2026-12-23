include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/Uart.cmake")

doom_cpu_add_rtl_block(NAME ddr3_bench SOURCES "../../rtl/boards/ddr3_bench.v")
doom_cpu_add_rtl_block(NAME ddr3_console SOURCES "../../rtl/boards/ddr3_console.v" DEPENDS uart)
foreach(unit IN ITEMS ddr3_bench ddr3_console)
    doom_cpu_add_design(
        NAME ${unit}
        ROOT ${unit}
        TOP ${unit}
        HDL verilog-2005
        SIM_TESTS "../../tests/rtl/${unit}"
    )
endforeach()
doom_cpu_add_design_config(
    DESIGN ddr3_bench
    NAME small
    PARAMETERS ADDR_BITS=8 SAMPLE_BITS=5 TIMEOUT_BITS=10
)
doom_cpu_add_design_config(DESIGN ddr3_console NAME fast PARAMETERS CLKS_PER_BIT=16)
