include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/ArtyGameSoc.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ArtyReset.cmake")
if(NOT CMAKE_SCRIPT_MODE_FILE)
    include("${CMAKE_CURRENT_LIST_DIR}/Xc7Ddr3.cmake")
endif()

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

# The board translates clock, baud, boot address and panel pins.
# Forward every other setting unchanged or fail during configuration.
function(_doom_cpu_arty_game_board config model)
    if(CACHED_STORAGE_ONLY AND NOT config STREQUAL "storage-tft")
        return()
    endif()
    set(key "DOOM_CPU_DESIGN.cached_soc.CONFIG.${model}")
    get_property(devices GLOBAL PROPERTY "${key}.DEPENDS")
    get_property(defines GLOBAL PROPERTY "${key}.DEFINES")
    get_property(parameters GLOBAL PROPERTY "${key}.PARAMETERS")
    get_property(rom GLOBAL PROPERTY "${key}.ROM_PROFILE")
    if(CACHED_STORAGE_ONLY)
        # A nested generate renames high_speed.cpu_pll and changes placement
        # inputs. The wrapper checks the selected primitive against CPU_HZ.
        list(APPEND defines ARTY_CPU_MMCM)
    endif()
    if("ENABLE_LCD=1" IN_LIST parameters)
        list(APPEND defines ARTY_LCD_PINS)
    endif()
    list(
        REMOVE_ITEM parameters
        "CLOCK_HZ=${CACHED_CPU_HZ}"
        "UART0_BAUD=${CACHED_BAUD}"
        RESET_PC=0
        ENABLE_LCD=1
    )
    _doom_cpu_soc_top_parameters(arty_a7_game board_parameters)
    if(NOT CACHED_CONSOLE IN_LIST defines)
        list(FILTER board_parameters EXCLUDE REGEX "^(INPUTS_BITS$|UART0_)")
    endif()
    foreach(setting IN LISTS parameters)
        string(REGEX REPLACE "=.*$" "" name "${setting}")
        if(NOT name IN_LIST board_parameters)
            message(
                FATAL_ERROR
                "Arty board '${config}' cannot apply ${setting} from model '${model}'"
            )
        endif()
    endforeach()
    if(CACHED_POWER IN_LIST defines)
        list(APPEND devices arty_xadc)
    endif()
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
            CPU_HZ=${CACHED_CPU_HZ}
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
doom_cpu_add_rtl_block(NAME arty_xadc SOURCES "../../rtl/boards/arty_xadc.v")
_doom_cpu_arty_game_board(power-tft console-power-tft)
_doom_cpu_arty_game_board(storage-tft console-storage-tft)
