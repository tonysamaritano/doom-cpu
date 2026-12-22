include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomAlu.cmake")

doom_cpu_add_rtl_block(
    NAME risc_doom_execute
    SOURCES "../../rtl/cores/risc_doom/risc_doom_execute.v"
    DEPENDS risc_doom_alu
)
doom_cpu_add_design(
    NAME risc_doom_execute
    ROOT risc_doom_execute
    TOP risc_doom_execute
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/risc_doom/execute"
)
doom_cpu_add_design_config(DESIGN risc_doom_execute NAME default)
