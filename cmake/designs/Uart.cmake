include_guard(GLOBAL)

doom_cpu_add_rtl_block(NAME uart SOURCES "../../rtl/peripherals/uart/uart.v")
doom_cpu_add_design(NAME uart ROOT uart TOP uart HDL verilog-2005 SIM_TESTS "../../tests/rtl/uart")
doom_cpu_add_design_config(DESIGN uart NAME default)
doom_cpu_add_design_config(DESIGN uart NAME buffered PARAMETERS RX_DEPTH=64)
