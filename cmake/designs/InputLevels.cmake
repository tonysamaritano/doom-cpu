include_guard(GLOBAL)
doom_cpu_add_rtl_block(
    NAME input_levels
    SOURCES "../../rtl/peripherals/input_levels/input_levels.v"
)
doom_cpu_add_design(
    NAME input_levels
    ROOT input_levels
    TOP input_levels
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/input_levels"
)
doom_cpu_add_design_config(DESIGN input_levels NAME default)
