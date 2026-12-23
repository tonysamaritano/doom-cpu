include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/AsyncFifo.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomSoc.cmake")

doom_cpu_add_rtl_block(
    NAME arty_graphics
    SOURCES "../../rtl/soc/arty_graphics.v" "../../rtl/soc/arty_lcd.v"
    DEPENDS async_fifo sram texel_pipeline_v1 pico_lcd
)
doom_cpu_add_design(
    NAME arty_graphics
    ROOT arty_graphics
    TOP arty_graphics
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/arty_graphics"
)
doom_cpu_add_design_config(DESIGN arty_graphics NAME default)
doom_cpu_add_design_config(DESIGN arty_graphics NAME lcd PARAMETERS ENABLE_LCD=1 CLOCK_HZ=65000)
