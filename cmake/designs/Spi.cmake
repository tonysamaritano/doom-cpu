include_guard(GLOBAL)
doom_cpu_add_rtl_block(NAME spi_byte SOURCES "../../rtl/peripherals/spi/spi_byte.v")
doom_cpu_add_rtl_block(NAME spi SOURCES "../../rtl/peripherals/spi/spi.v" DEPENDS spi_byte)
doom_cpu_add_rtl_block(
    NAME pico_lcd
    SOURCES "../../rtl/peripherals/spi/pico_lcd.v"
    DEPENDS spi_byte
)
doom_cpu_add_design(NAME spi ROOT spi TOP spi HDL verilog-2005 SIM_TESTS "../../tests/rtl/spi")
doom_cpu_add_design_config(DESIGN spi NAME default)
