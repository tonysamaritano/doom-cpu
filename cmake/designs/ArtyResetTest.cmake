include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/ArtyGameSoc.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ArtyReset.cmake")

doom_cpu_add_rtl_block(
    NAME arty_reset_test
    SOURCES "../../tests/rtl/arty_reset/arty_reset_test.v"
    DEPENDS arty_reset cached_system arty_base_map lcd_controller
)
doom_cpu_add_design(NAME arty_reset_test ROOT arty_reset_test TOP arty_reset_test HDL verilog-2005)
doom_cpu_add_design_config(
    DESIGN arty_reset_test
    NAME default
    ROM_PROFILE rd32imd-arty-boot
    DEFINES ${arty_core_defines}
    PARAMETERS RESET_PC=${ARTY_GAME_DDR_BASE} CLOCK_HZ=${CACHED_CPU_HZ}
)
