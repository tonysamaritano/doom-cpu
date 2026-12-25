include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/ArtyGameMap.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ArtyCache.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ArtyGraphics.cmake")

get_property(arty_core_blocks GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${ARTY_GAME_CPU}.BLOCKS")
get_property(arty_core_defines GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${ARTY_GAME_CPU}.DEFINES")
set(map_dir "${PROJECT_BINARY_DIR}/targets/arty-soc-map")
set(layout arty)
get_property(header GLOBAL PROPERTY "DOOM_CPU_MAP.${layout}.HEADER")
if(NOT CMAKE_SCRIPT_MODE_FILE)
    file(CONFIGURE OUTPUT "${map_dir}/cached_windows.vh" CONTENT "@header@" @ONLY)
endif()
doom_cpu_add_rtl_block(NAME arty_boot_rom SOURCES "../../rtl/memory/arty_boot_rom.v")
doom_cpu_add_memory_macro(arty_boot_rom BLOCK arty_boot_rom)
doom_cpu_add_rtl_block(
    NAME arty_game_soc
    SOURCES "../../rtl/soc/arty_game_soc.v"
    HEADERS "${map_dir}/cached_windows.vh"
    INCLUDE_DIRS "${map_dir}"
    DEPENDS ${arty_core_blocks} risc_doom_system arty_boot_rom arty_cache arty_graphics sram uart
)
doom_cpu_add_rtl_block(NAME arty_perf SOURCES "../../rtl/soc/arty_perf.v")
doom_cpu_add_rtl_block(NAME arty_cached_system DEPENDS arty_game_soc arty_perf)
doom_cpu_add_design(NAME arty_game_soc ROOT arty_cached_system TOP arty_game_soc HDL verilog-2005)
set_property(GLOBAL PROPERTY DOOM_CPU_DESIGN.arty_game_soc.LAYOUT "${layout}")
set(ARTY_GAME_BAUD 500000)
set(ARTY_GAME_MHZ 65)
# The simulator and the board share the divider from the 1 GHz PLL.
set(ARTY_GAME_GFX_MHZ 25)
math(EXPR gfx_remainder "1000 % ${ARTY_GAME_GFX_MHZ}")
if(gfx_remainder)
    message(FATAL_ERROR "The Arty graphics clock must divide 1000 MHz exactly")
endif()
math(EXPR ARTY_GAME_GFX_DIVIDE "1000 / ${ARTY_GAME_GFX_MHZ}")

math(EXPR cpu_hz "${ARTY_GAME_MHZ} * 1000000")
math(EXPR uart_divider "${cpu_hz} / ${ARTY_GAME_BAUD}")
function(_doom_cpu_game_model config reset_pc)
    doom_cpu_add_soc_hardware(
        arty-${config}
        DESIGN arty_game_soc
        CONFIG ${config}
        ROM_PROFILE rd32imd-arty-boot
        CORE ${ARTY_GAME_CPU}
        PARAMETERS CLOCK_HZ=${cpu_hz} UART_CLKS_PER_BIT=${uart_divider} RESET_PC=${reset_pc} ${ARGN}
    )
endfunction()
_doom_cpu_game_model(boot 0)
_doom_cpu_game_model(game ${ARTY_GAME_DDR_BASE})
_doom_cpu_game_model(small ${ARTY_GAME_DDR_BASE} I_INDEX_BITS=7)
_doom_cpu_game_model(lcd ${ARTY_GAME_DDR_BASE} ENABLE_LCD=1)
_doom_cpu_game_model(lcd-boot 0 ENABLE_LCD=1)

doom_cpu_add_soc_view(
    rd32imd-arty-boot
    HARDWARE arty-boot
    BSP rd32i-base
    ROM_REGION rom0
    STACK_REGION arty_sram
    MEMORIES rom0 arty_sram game
    PERIPHERALS uart0
)
# The loader jumps to the guest and never returns. DEMO1 can reclaim its
# SRAM for the stack. Keep the DDR data window under its existing SRAM0 ID.
function(_doom_cpu_game_application profile hardware stack)
    set(memories game_code game_data graphics)
    if(NOT stack IN_LIST memories)
        list(APPEND memories ${stack})
    endif()
    doom_cpu_add_soc_view(
        ${profile}
        HARDWARE ${hardware}
        BSP headless
        ROM_REGION game_code
        DATA_REGION game_data
        STACK_REGION ${stack}
        MEMORIES ${memories}
        PERIPHERALS uart0 perf ${ARGN}
    )
endfunction()
_doom_cpu_game_application(rd32imd-e1m1 arty-game game_data)
_doom_cpu_game_application(rd32imd-e1m1-tp1 arty-game game_data tp1)
_doom_cpu_game_application(rd32imd-demo1 arty-game scratch)
_doom_cpu_game_application(rd32imd-demo1-tp1 arty-game scratch tp1)
_doom_cpu_game_application(rd32imd-demo1-lcd arty-lcd scratch tp1 lcd)
