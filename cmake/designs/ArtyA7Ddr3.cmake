include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/Ddr3Bench.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/Xc7Ddr3.cmake")

doom_cpu_add_rtl_block(
    NAME arty_a7_ddr3
    SOURCES "../../rtl/boards/arty_a7_ddr3.v"
    DEPENDS ddr3_bench ddr3_console xc7_ddr3
)
doom_cpu_add_design(NAME arty_a7_ddr3 ROOT arty_a7_ddr3 TOP arty_a7_ddr3 HDL verilog-2005)
doom_cpu_add_design_config(DESIGN arty_a7_ddr3 NAME default)
