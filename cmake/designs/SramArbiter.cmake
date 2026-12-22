include_guard(GLOBAL)
doom_cpu_add_rtl_block(NAME sram_arbiter SOURCES "../../rtl/memory/sram_arbiter.v")
doom_cpu_add_design(
    NAME sram_arbiter
    ROOT sram_arbiter
    TOP sram_arbiter
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/sram_arbiter"
)
doom_cpu_add_design_config(DESIGN sram_arbiter NAME default)
