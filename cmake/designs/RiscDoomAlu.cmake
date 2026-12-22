include_guard(GLOBAL)

doom_cpu_add_rtl_block(
    NAME risc_doom_alu
    INCLUDE_DIRS "../../rtl/cores/risc_doom"
    HEADERS "../../rtl/cores/risc_doom/risc_doom_alu_ops.vh"
    SOURCES "../../rtl/cores/risc_doom/risc_doom_alu.v"
)
doom_cpu_add_design(
    NAME risc_doom_alu
    ROOT risc_doom_alu
    TOP risc_doom_alu
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/risc_doom/alu"
)
doom_cpu_add_design_config(DESIGN risc_doom_alu NAME default)
