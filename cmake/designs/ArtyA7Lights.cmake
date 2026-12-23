include_guard(GLOBAL)

doom_cpu_add_rtl_block(NAME arty_a7_lights SOURCES "../../rtl/boards/arty_a7_lights.v")
doom_cpu_add_design(
    NAME arty_a7_lights
    ROOT arty_a7_lights
    TOP arty_a7_lights
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/arty_a7_lights"
)
doom_cpu_add_design_config(DESIGN arty_a7_lights NAME default)
