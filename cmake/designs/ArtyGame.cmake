include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/ArtyGameSoc.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ArtyReset.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/Xc7Ddr3.cmake")

if(NOT CACHED_MEMORY_PERIOD_NS EQUAL 12)
    message(FATAL_ERROR "The Arty DDR controller requires a 12 ns clock")
endif()
math(EXPR gfx_remainder "1000 % ${CACHED_GFX_MHZ}")
if(gfx_remainder)
    message(FATAL_ERROR "The Arty graphics clock must divide 1000 MHz exactly")
endif()
math(EXPR ARTY_GAME_GFX_DIVIDE "1000 / ${CACHED_GFX_MHZ}")

doom_cpu_add_rtl_block(
    NAME arty_a7_game
    SOURCES "../../rtl/boards/arty_a7_game.v"
    DEPENDS arty_cached_system arty_reset xc7_ddr3
)
doom_cpu_add_design(NAME arty_a7_game ROOT arty_a7_game TOP arty_a7_game HDL verilog-2005)

function(_doom_cpu_arty_game_board config)
    set(devices "")
    if(config STREQUAL "lcd")
        list(APPEND arty_core_defines ARTY_LCD_PINS)
        set(devices DEPENDS arty_lcd)
    endif()
    doom_cpu_add_design_config(
        DESIGN arty_a7_game
        NAME ${config}
        ${devices}
        ROM_PROFILE rd32imd-arty-boot
        DEFINES ${arty_core_defines}
        PARAMETERS CPU_MHZ=${CACHED_CPU_MHZ} GFX_DIVIDE=${ARTY_GAME_GFX_DIVIDE} BAUD=${CACHED_BAUD}
    )
endfunction()
_doom_cpu_arty_game_board(default)
_doom_cpu_arty_game_board(lcd)
