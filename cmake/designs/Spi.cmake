include_guard(GLOBAL)
doom_cpu_add_rtl_block(NAME spi SOURCES "../../rtl/peripherals/spi/spi.v")
doom_cpu_add_design(NAME spi ROOT spi TOP spi HDL verilog-2005 SIM_TESTS "../../tests/rtl/spi")
doom_cpu_add_design_config(DESIGN spi NAME default)
