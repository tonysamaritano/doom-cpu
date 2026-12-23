include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/ArtyE1M1Map.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ArtyCache.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ArtyGraphics.cmake")

get_property(arty_core_blocks GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${ARTY_E1M1_CPU}.BLOCKS")
get_property(arty_core_defines GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${ARTY_E1M1_CPU}.DEFINES")
set(map_dir "${PROJECT_BINARY_DIR}/targets/arty-soc-map")
set(layout arty)
get_property(header GLOBAL PROPERTY "DOOM_CPU_MAP.${layout}.HEADER")
if(NOT CMAKE_SCRIPT_MODE_FILE)
    file(CONFIGURE OUTPUT "${map_dir}/cached_windows.vh" CONTENT "@header@" @ONLY)
endif()
doom_cpu_add_rtl_block(NAME arty_boot_rom SOURCES "../../rtl/memory/arty_boot_rom.v")
doom_cpu_add_memory_macro(arty_boot_rom BLOCK arty_boot_rom)
doom_cpu_add_rtl_block(
    NAME arty_e1m1_soc
    SOURCES "../../rtl/soc/arty_e1m1_soc.v"
    HEADERS "${map_dir}/cached_windows.vh"
    INCLUDE_DIRS "${map_dir}"
    DEPENDS ${arty_core_blocks} risc_doom_system arty_boot_rom arty_cache arty_graphics sram uart
)
doom_cpu_add_rtl_block(NAME arty_perf SOURCES "../../rtl/soc/arty_perf.v")
doom_cpu_add_rtl_block(NAME arty_cached_system DEPENDS arty_e1m1_soc arty_perf)
doom_cpu_add_design(NAME arty_e1m1_soc ROOT arty_cached_system TOP arty_e1m1_soc HDL verilog-2005)
set_property(GLOBAL PROPERTY DOOM_CPU_DESIGN.arty_e1m1_soc.LAYOUT "${layout}")
set(ARTY_E1M1_BAUD 500000)
set(ARTY_E1M1_MHZ 65)
set(ARTY_E1M1_GFX_DIVIDE 40)
math(EXPR cpu_hz "${ARTY_E1M1_MHZ} * 1000000")
math(EXPR uart_divider "${cpu_hz} / ${ARTY_E1M1_BAUD}")
function(_doom_cpu_e1m1_model config reset_pc)
    doom_cpu_add_soc_hardware(
        arty-${config}
        DESIGN arty_e1m1_soc
        CONFIG ${config}
        ROM_PROFILE rd32imd-arty-boot
        CORE ${ARTY_E1M1_CPU}
        PARAMETERS CLOCK_HZ=${cpu_hz} UART_CLKS_PER_BIT=${uart_divider} RESET_PC=${reset_pc} ${ARGN}
    )
endfunction()
_doom_cpu_e1m1_model(boot 0)
_doom_cpu_e1m1_model(game ${ARTY_E1M1_DDR_BASE})
_doom_cpu_e1m1_model(small ${ARTY_E1M1_DDR_BASE} I_INDEX_BITS=7)
_doom_cpu_e1m1_model(lcd ${ARTY_E1M1_DDR_BASE} ENABLE_LCD=1)
_doom_cpu_e1m1_model(lcd-boot 0 ENABLE_LCD=1)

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
function(_doom_cpu_e1m1_application profile hardware stack)
    set(memories e1m1_code e1m1_data graphics)
    if(NOT stack IN_LIST memories)
        list(APPEND memories ${stack})
    endif()
    doom_cpu_add_soc_view(
        ${profile}
        HARDWARE ${hardware}
        BSP headless
        ROM_REGION e1m1_code
        DATA_REGION e1m1_data
        STACK_REGION ${stack}
        MEMORIES ${memories}
        PERIPHERALS uart0 perf ${ARGN}
    )
endfunction()
_doom_cpu_e1m1_application(rd32imd-e1m1 arty-game e1m1_data)
_doom_cpu_e1m1_application(rd32imd-e1m1-tp1 arty-game e1m1_data tp1)
_doom_cpu_e1m1_application(rd32imd-demo1 arty-game scratch)
_doom_cpu_e1m1_application(rd32imd-demo1-tp1 arty-game scratch tp1)
_doom_cpu_e1m1_application(rd32imd-demo1-lcd arty-lcd scratch tp1 lcd)
