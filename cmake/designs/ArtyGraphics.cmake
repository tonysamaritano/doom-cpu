include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/CachedTiming.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/AsyncFifo.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomSoc.cmake")

doom_cpu_add_rtl_block(NAME arty_snapshot SOURCES "../../rtl/memory/arty_snapshot.v")
doom_cpu_add_memory_macro(arty_snapshot BLOCK arty_snapshot)
doom_cpu_add_rtl_block(NAME arty_palette SOURCES "../../rtl/memory/arty_palette.v")
doom_cpu_add_memory_macro(arty_palette BLOCK arty_palette)
doom_cpu_add_rtl_block(
    NAME frame_capture
    SOURCES "../../rtl/soc/frame_capture.v"
    DEPENDS arty_snapshot arty_palette
)
doom_cpu_add_rtl_block(NAME tft_8080 SOURCES "../../rtl/peripherals/display/tft_8080.v")
doom_cpu_add_rtl_block(NAME tft_scanout SOURCES "../../rtl/soc/tft_scanout.v" DEPENDS tft_8080)
doom_cpu_add_design(
    NAME tft_scanout
    ROOT tft_scanout
    TOP tft_scanout
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/tft_scanout"
)
doom_cpu_add_design_config(DESIGN tft_scanout NAME default PARAMETERS CLOCK_HZ=65000)
doom_cpu_add_rtl_block(NAME lcd_scanout SOURCES "../../rtl/soc/lcd_scanout.v" DEPENDS pico_lcd)
doom_cpu_add_rtl_block(
    NAME arty_lcd
    SOURCES "../../rtl/soc/arty_lcd.v"
    DEPENDS frame_capture lcd_scanout
)
doom_cpu_add_rtl_block(
    NAME arty_graphics
    SOURCES "../../rtl/soc/arty_graphics.v"
    DEPENDS async_fifo sram texel_pipeline_v1
)
doom_cpu_add_design(
    NAME arty_graphics
    ROOT arty_graphics
    TOP arty_graphics
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/arty_graphics"
)
doom_cpu_add_design_config(DESIGN arty_graphics NAME default PARAMETERS CLOCK_HZ=${CACHED_CPU_HZ})
doom_cpu_add_design_config(
    DESIGN arty_graphics
    NAME lcd
    PARAMETERS ENABLE_LCD=1 CLOCK_HZ=65000
    DEPENDS arty_lcd
)
