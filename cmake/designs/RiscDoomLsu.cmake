include_guard(GLOBAL)

doom_cpu_add_rtl_block(NAME risc_doom_lsu
    INCLUDE_DIRS "../../rtl/cores/risc_doom"
    HEADERS "../../rtl/cores/risc_doom/risc_doom_lsu_ops.vh"
    SOURCES "../../rtl/cores/risc_doom/risc_doom_lsu.v"
)
doom_cpu_add_design(NAME risc_doom_lsu
    ROOT risc_doom_lsu
    TOP risc_doom_lsu
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/risc_doom/lsu"
)
doom_cpu_add_design_config(DESIGN risc_doom_lsu NAME default)
