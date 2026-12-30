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
doom_cpu_add_rtl_block(
    NAME sd_spi
    SOURCES "../../rtl/peripherals/spi/sd_spi.v"
    DEPENDS spi_byte
)
doom_cpu_add_design(
    NAME sd_spi
    ROOT sd_spi
    TOP sd_spi
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/sd_spi"
)
doom_cpu_add_design_config(DESIGN sd_spi NAME default)

doom_cpu_add_rtl_block(
    NAME flash_reader
    SOURCES "../../rtl/peripherals/spi/flash_reader.v"
    DEPENDS spi_byte
)
doom_cpu_add_design(
    NAME flash_reader
    ROOT flash_reader
    TOP flash_reader
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/flash_reader"
)
doom_cpu_add_design_config(DESIGN flash_reader NAME default)
