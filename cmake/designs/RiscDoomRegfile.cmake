include_guard(GLOBAL)

doom_cpu_add_rtl_block(
    NAME risc_doom_regfile
    SOURCES "../../rtl/cores/risc_doom/risc_doom_regfile.v"
)
doom_cpu_add_design(
    NAME risc_doom_regfile
    ROOT risc_doom_regfile
    TOP risc_doom_regfile
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/risc_doom/regfile"
)
doom_cpu_add_design_config(DESIGN risc_doom_regfile NAME default)
