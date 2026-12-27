include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/ArtyGameMap.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ArtyCache.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ArtyGraphics.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/IrqTimer.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/InputLevels.cmake")

get_property(arty_core_blocks GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${ARTY_GAME_CPU}.BLOCKS")
get_property(arty_core_defines GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${ARTY_GAME_CPU}.DEFINES")
set(map_dir "${PROJECT_BINARY_DIR}/targets/arty-soc-map")
set(layout arty)
get_property(header GLOBAL PROPERTY "DOOM_CPU_MAP.${layout}.HEADER")
if(NOT CMAKE_SCRIPT_MODE_FILE)
    file(CONFIGURE OUTPUT "${map_dir}/cached_windows.vh" CONTENT "@header@" @ONLY)
    foreach(variant IN ITEMS console flash net)
        get_property(header GLOBAL PROPERTY "DOOM_CPU_MAP.arty_${variant}.HEADER")
        file(CONFIGURE OUTPUT "${map_dir}/${variant}_windows.vh" CONTENT "@header@" @ONLY)
    endforeach()
endif()
doom_cpu_add_rtl_block(
    NAME arty_console_map
    HEADERS "${map_dir}/console_windows.vh"
    DEPENDS irq_timer input_levels
)
set_property(GLOBAL PROPERTY DOOM_CPU_MAP.arty.VARIANT.console.LAYOUT arty_console)
set_property(GLOBAL PROPERTY DOOM_CPU_MAP.arty.VARIANT.console.DEFINES CACHED_CONSOLE)
set_property(GLOBAL PROPERTY DOOM_CPU_MAP.arty.VARIANT.console.DEPENDS arty_console_map)
doom_cpu_add_rtl_block(
    NAME arty_flash_map
    HEADERS "${map_dir}/flash_windows.vh"
    DEPENDS irq_timer input_levels flash_reader
)
set_property(GLOBAL PROPERTY DOOM_CPU_MAP.arty.VARIANT.flash.LAYOUT arty_flash)
set_property(GLOBAL PROPERTY DOOM_CPU_MAP.arty.VARIANT.flash.DEFINES CACHED_CONSOLE CACHED_FLASH)
set_property(GLOBAL PROPERTY DOOM_CPU_MAP.arty.VARIANT.flash.DEPENDS arty_flash_map)
include("${CMAKE_CURRENT_LIST_DIR}/AsyncFifo.cmake")
doom_cpu_add_rtl_block(
    NAME mii_mac
    SOURCES "../../rtl/peripherals/ethernet/mii_mac.v"
    DEPENDS async_fifo
)
doom_cpu_add_design(
    NAME mii_mac
    ROOT mii_mac
    TOP mii_mac
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/mii_mac"
)
doom_cpu_add_design_config(DESIGN mii_mac NAME default)
doom_cpu_add_rtl_block(
    NAME arty_net_map
    HEADERS "${map_dir}/net_windows.vh"
    DEPENDS irq_timer input_levels mii_mac
)
set_property(GLOBAL PROPERTY DOOM_CPU_MAP.arty.VARIANT.net.LAYOUT arty_net)
set_property(GLOBAL PROPERTY DOOM_CPU_MAP.arty.VARIANT.net.DEFINES CACHED_CONSOLE CACHED_ETHERNET)
set_property(GLOBAL PROPERTY DOOM_CPU_MAP.arty.VARIANT.net.DEPENDS arty_net_map)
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
include("${CMAKE_CURRENT_LIST_DIR}/CachedTiming.cmake")
function(_doom_cpu_game_model config reset_pc)
    doom_cpu_add_soc_hardware(
        arty-${config}
        DESIGN arty_game_soc
        CONFIG ${config}
        ROM_PROFILE rd32imd-arty-boot
        CORE ${ARTY_GAME_CPU}
        PARAMETERS CLOCK_HZ=${CACHED_CPU_HZ} RESET_PC=${reset_pc} ${ARGN}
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

function(_doom_cpu_console_hardware config depth)
    set(variant console)
    set(loader rd32imd-arty-boot)
    if(config STREQUAL "console-net")
        set(variant net)
    elseif(config STREQUAL "console-flash-lcd")
        set(variant flash)
        set(loader rd32imd-flash-boot)
    endif()
    doom_cpu_add_soc_hardware(
        arty-${config}
        DESIGN arty_game_soc
        CONFIG ${config}
        MAP_VARIANT ${variant}
        ROM_PROFILE ${loader}
        CORE ${ARTY_GAME_CPU}
        PARAMETERS
            CLOCK_HZ=${CACHED_CPU_HZ}
            RESET_PC=0
            INPUTS_BITS=${CACHED_INPUT_BITS}
            UART0_RX_DEPTH=${depth}
            UART0_RX_TRIGGER=${CACHED_CONSOLE_RX_TRIGGER}
            UART0_TX_DEPTH=${CACHED_CONSOLE_TX_DEPTH}
            UART0_TX_TRIGGER=${CACHED_CONSOLE_TX_TRIGGER}
            ${ARGN}
    )
endfunction()
_doom_cpu_console_hardware(console ${CACHED_CONSOLE_RX_DEPTH})
_doom_cpu_console_hardware(console-net ${CACHED_CONSOLE_RX_DEPTH})
_doom_cpu_console_hardware(console-lcd ${CACHED_CONSOLE_RX_DEPTH} ENABLE_LCD=1)
_doom_cpu_console_hardware(console-flash-lcd ${CACHED_CONSOLE_RX_DEPTH} ENABLE_LCD=1)
doom_cpu_add_soc_view(
    rd32imd-flash-boot
    HARDWARE arty-console-flash-lcd
    BSP rd32i-base
    ROM_REGION rom0
    STACK_REGION arty_sram
    MEMORIES rom0 arty_sram game
    PERIPHERALS uart0 inputs flash
)
# Negative control only. Run the same LCD guest with half the receive capacity.
math(EXPR shallow_depth "${CACHED_CONSOLE_RX_DEPTH} / 2")
_doom_cpu_console_hardware(console-shallow-lcd ${shallow_depth} ENABLE_LCD=1)
function(_doom_cpu_console_view config)
    doom_cpu_add_soc_view(
        rd32imd-${config}
        HARDWARE arty-${config}
        BSP rd32i-base
        ROM_REGION game_code
        DATA_REGION game_data
        STACK_REGION scratch
        MEMORIES game_code game_data graphics scratch
        PERIPHERALS console_uart perf tp1 irq_timer inputs ${ARGN}
    )
endfunction()
_doom_cpu_console_view(console)
_doom_cpu_console_view(console-lcd lcd)
_doom_cpu_console_view(console-net ethernet)
# The functional runner enters the headless application after boot.
set_property(
    GLOBAL
    PROPERTY DOOM_CPU_SOC.rd32imd-console.UART0_CLKS_PER_BIT "${CACHED_UART_CLKS_PER_BIT}"
)
set_property(GLOBAL PROPERTY DOOM_CPU_INTERPRETER_CONSOLE rd32imd-console)
