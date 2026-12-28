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
    DEPENDS cached_system arty_reset arty_flash_startup xc7_ddr3
)
doom_cpu_add_design(NAME arty_a7_game ROOT arty_a7_game TOP arty_a7_game HDL verilog-2005)

# Use the same device set and FIFO parameters as the bootable RTL model.
function(_doom_cpu_arty_game_board config model)
    set(key "DOOM_CPU_DESIGN.cached_soc.CONFIG.${model}")
    get_property(devices GLOBAL PROPERTY "${key}.DEPENDS")
    get_property(defines GLOBAL PROPERTY "${key}.DEFINES")
    get_property(parameters GLOBAL PROPERTY "${key}.PARAMETERS")
    get_property(rom GLOBAL PROPERTY "${key}.ROM_PROFILE")
    if("ENABLE_LCD=1" IN_LIST parameters)
        list(APPEND defines ARTY_LCD_PINS)
    endif()
    list(
        FILTER parameters
        INCLUDE
        REGEX "^(UART0_(RX|TX)_(DEPTH|TRIGGER)|INPUTS_BITS|ENABLE_STREAM|ENABLE_TFT)="
    )
    if(devices)
        list(PREPEND devices DEPENDS)
    endif()
    doom_cpu_add_design_config(
        DESIGN arty_a7_game
        NAME ${config}
        ${devices}
        ROM_PROFILE ${rom}
        DEFINES ${defines}
        PARAMETERS
            CPU_MHZ=${CACHED_CPU_MHZ}
            GFX_DIVIDE=${ARTY_GAME_GFX_DIVIDE}
            BAUD=${CACHED_BAUD}
            ${parameters}
    )
endfunction()
_doom_cpu_arty_game_board(default boot)
_doom_cpu_arty_game_board(lcd lcd-boot)
_doom_cpu_arty_game_board(console console)
_doom_cpu_arty_game_board(console-net console-net)
_doom_cpu_arty_game_board(console-lcd console-lcd)
_doom_cpu_arty_game_board(flash console-flash-lcd)
_doom_cpu_arty_game_board(flash-net console-flash-net)
_doom_cpu_arty_game_board(stream console-flash-stream)
_doom_cpu_arty_game_board(stream-tft console-flash-stream-tft)
