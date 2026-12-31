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
include("${CMAKE_CURRENT_LIST_DIR}/AsyncFifo.cmake")
doom_cpu_add_rtl_block(
    NAME mii_mac
    SOURCES "../../rtl/peripherals/ethernet/mii_mac.v"
    DEPENDS async_fifo dual_clock_ram
)
doom_cpu_add_design(
    NAME mii_mac
    ROOT mii_mac
    TOP mii_mac
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/mii_mac"
)
doom_cpu_add_design_config(DESIGN mii_mac NAME default)
doom_cpu_add_design_config(DESIGN mii_mac NAME stream PARAMETERS ENABLE_DMA=1)
doom_cpu_add_rtl_block(
    NAME indexed_scanout
    SOURCES "../../rtl/peripherals/ethernet/indexed_scanout.v"
)
doom_cpu_add_design(
    NAME indexed_scanout
    ROOT indexed_scanout
    TOP indexed_scanout
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/indexed_scanout"
)
doom_cpu_add_design_config(DESIGN indexed_scanout NAME default PARAMETERS CLOCK_HZ=${CACHED_CPU_HZ})
# Derive the package pin flags, simulator features, source closure and
# RTL include directory from the same address map.
function(_cached_map variant map)
    cmake_parse_arguments(PARSE_ARGV 2 option "STREAM" "" "")
    if(option_UNPARSED_ARGUMENTS)
        message(FATAL_ERROR "Unknown map option '${option_UNPARSED_ARGUMENTS}'")
    endif()
    set(key "DOOM_CPU_MAP.arty.VARIANT.${variant}")
    set(dir "${map_dir}/${variant}")
    set(defines "")
    set(devices "")
    foreach(field IN ITEMS WINDOWS HEADER ABSENT INTERRUPTS)
        get_property(${field} GLOBAL PROPERTY "DOOM_CPU_MAP.${map}.${field}")
    endforeach()
    # See CACHED_POWER in cached_soc.v. Even a tied-off decoder changes
    # the stock mapping. Omit its slot from unmetered RTL as well.
    list(REMOVE_ITEM ABSENT meter sd)
    foreach(port IN LISTS ABSENT)
        string(TOUPPER "${port}" id)
        string(APPEND HEADER "localparam integer ${id}_SLOT = -1;\n")
    endforeach()
    if(NOT CMAKE_SCRIPT_MODE_FILE)
        file(CONFIGURE OUTPUT "${dir}/cached_windows.vh" CONTENT "@HEADER@@INTERRUPTS@" @ONLY)
    endif()
    if(irq_timer IN_LIST WINDOWS)
        list(APPEND defines CACHED_CONSOLE)
        list(APPEND devices irq_timer)
    endif()
    if(inputs IN_LIST WINDOWS)
        list(APPEND devices input_levels)
    endif()
    if(flash IN_LIST WINDOWS)
        list(APPEND defines CACHED_FLASH)
        list(APPEND devices flash_reader)
    endif()
    if(ethernet IN_LIST WINDOWS)
        list(APPEND defines CACHED_ETHERNET)
        list(APPEND devices mii_mac)
    endif()
    if(sd IN_LIST WINDOWS)
        list(APPEND defines CACHED_SD)
        list(APPEND devices sd_spi)
    endif()
    if(meter IN_LIST WINDOWS)
        list(APPEND defines CACHED_POWER)
        list(APPEND devices power_meter)
    endif()
    if(option_STREAM)
        if(NOT ethernet IN_LIST WINDOWS)
            message(FATAL_ERROR "The picture sender requires an Ethernet MAC in '${map}'")
        endif()
        list(APPEND defines CACHED_STREAM)
        list(APPEND devices indexed_scanout)
        set_property(GLOBAL PROPERTY "${key}.PARAMETERS" ENABLE_STREAM=1)
    endif()
    if(devices)
        list(PREPEND devices DEPENDS)
    endif()
    doom_cpu_add_rtl_block(
        NAME arty_${variant}_map
        HEADERS "${dir}/cached_windows.vh"
        INCLUDE_DIRS "${dir}" ${devices}
    )
    set_property(GLOBAL PROPERTY "${key}.LAYOUT" ${map})
    set_property(GLOBAL PROPERTY "${key}.DEFINES" "${defines}")
    set_property(GLOBAL PROPERTY "${key}.DEPENDS" arty_${variant}_map)
endfunction()
_cached_map(base arty)
_cached_map(console arty_console)
_cached_map(flash arty_flash)
_cached_map(net arty_net)
_cached_map(flash_net arty_flash_net)
_cached_map(stream arty_stream STREAM)
_cached_map(flash_stream arty_flash_stream STREAM)
_cached_map(power arty_power STREAM)
_cached_map(storage arty_storage STREAM)
doom_cpu_add_rtl_block(NAME cached_boot_rom SOURCES "../../rtl/memory/cached_boot_rom.v")
doom_cpu_add_memory_macro(cached_boot_rom BLOCK cached_boot_rom)
doom_cpu_add_rtl_block(
    NAME cached_soc
    SOURCES "../../rtl/soc/cached_soc.v"
    DEPENDS
        ${arty_core_blocks}
        risc_doom_system
        cached_boot_rom
        line_cache
        cached_graphics
        sram
        uart
)
doom_cpu_add_rtl_block(NAME perf_counters SOURCES "../../rtl/soc/perf_counters.v")
doom_cpu_add_rtl_block(NAME cached_system DEPENDS cached_soc perf_counters)
doom_cpu_add_design(
    NAME cached_soc
    ROOT cached_system
    TOP cached_soc
    HDL verilog-2005
    SIM_CACHE CACHED_CPU_HZ
    SIM_PROBES "../../sim/arty_game/issue.vlt"
)
set_property(GLOBAL PROPERTY DOOM_CPU_DESIGN.cached_soc.LAYOUT "${layout}")
include("${CMAKE_CURRENT_LIST_DIR}/CachedTiming.cmake")
function(_doom_cpu_game_model config reset_pc)
    doom_cpu_add_soc_hardware(
        arty-${config}
        DESIGN cached_soc
        CONFIG ${config}
        MAP_VARIANT base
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

function(_doom_cpu_console_hardware config variant loader depth)
    doom_cpu_add_soc_hardware(
        arty-${config}
        DESIGN cached_soc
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
_doom_cpu_console_hardware(console console rd32imd-arty-boot ${CACHED_CONSOLE_RX_DEPTH})
_doom_cpu_console_hardware(console-net net rd32imd-arty-boot ${CACHED_CONSOLE_RX_DEPTH})
_doom_cpu_console_hardware(
    console-stream
    stream
    rd32imd-arty-boot
    ${CACHED_STREAM_RX_DEPTH}
    ENABLE_LCD=1
)
_doom_cpu_console_hardware(
    console-flash-stream
    flash_stream
    rd32imd-flash-boot
    ${CACHED_STREAM_RX_DEPTH}
    ENABLE_LCD=1
)
_doom_cpu_console_hardware(
    console-lcd
    console
    rd32imd-arty-boot
    ${CACHED_CONSOLE_RX_DEPTH}
    ENABLE_LCD=1
)
_doom_cpu_console_hardware(
    console-flash-lcd
    flash
    rd32imd-flash-boot
    ${CACHED_CONSOLE_RX_DEPTH}
    ENABLE_LCD=1
)
_doom_cpu_console_hardware(
    console-flash-net
    flash_net
    rd32imd-flash-net-boot
    ${CACHED_CONSOLE_RX_DEPTH}
)
doom_cpu_add_soc_view(
    rd32imd-flash-boot
    HARDWARE arty-console-flash-lcd
    BSP rd32i-base
    ROM_REGION rom0
    STACK_REGION arty_sram
    MEMORIES rom0 arty_sram game
    PERIPHERALS uart0 inputs flash
)
doom_cpu_add_soc_view(
    rd32imd-flash-net-boot
    HARDWARE arty-console-flash-net
    BSP rd32i-base
    ROM_REGION rom0
    STACK_REGION arty_sram
    MEMORIES rom0 arty_sram game
    PERIPHERALS uart0 inputs net_flash
)
# Keep the bus and firmware view identical when selecting the parallel mirror.
function(_arty_tft_mirror base)
    set(key "DOOM_CPU_DESIGN.cached_soc.CONFIG.${base}")
    foreach(field IN ITEMS DEFINES PARAMETERS DEPENDS ROM_PROFILE)
        get_property(${field} GLOBAL PROPERTY "${key}.${field}")
    endforeach()
    doom_cpu_add_design_config(
        DESIGN cached_soc
        NAME ${base}-tft
        DEFINES ${DEFINES} CACHED_TFT
        PARAMETERS ${PARAMETERS} ENABLE_TFT=1
        DEPENDS ${DEPENDS} tft_scanout
        ROM_PROFILE ${ROM_PROFILE}
    )
endfunction()
_arty_tft_mirror(console-stream)
_arty_tft_mirror(console-flash-stream)
_doom_cpu_console_hardware(
    console-power
    power
    rd32imd-flash-boot
    ${CACHED_STREAM_RX_DEPTH}
    ENABLE_LCD=1
)
_arty_tft_mirror(console-power)
_doom_cpu_console_hardware(
    console-storage
    storage
    rd32imd-flash-boot
    ${CACHED_STREAM_RX_DEPTH}
    ENABLE_LCD=1
)
_arty_tft_mirror(console-storage)

# Negative control only. Run the same LCD guest with half the receive capacity.
math(EXPR shallow_depth "${CACHED_CONSOLE_RX_DEPTH} / 2")
_doom_cpu_console_hardware(
    console-shallow-lcd
    console
    rd32imd-arty-boot
    ${shallow_depth}
    ENABLE_LCD=1
)
function(_doom_cpu_console_view config)
    set(timer irq_timer)
    set(uart console_uart)
    if(config STREQUAL "console-stream" OR config STREQUAL "console-storage")
        set(uart stream_uart)
        set(timer stream_timer)
    endif()
    doom_cpu_add_soc_view(
        rd32imd-${config}
        HARDWARE arty-${config}
        BSP rd32i-base
        ROM_REGION game_code
        DATA_REGION game_data
        STACK_REGION scratch
        MEMORIES game_code game_data graphics scratch
        PERIPHERALS ${uart} perf tp1 ${timer} inputs ${ARGN}
    )
endfunction()
_doom_cpu_console_view(console)
_doom_cpu_console_view(console-lcd lcd)
_doom_cpu_console_view(console-net ethernet)
_doom_cpu_console_view(console-stream ethernet lcd)
_doom_cpu_console_view(console-storage ethernet lcd sd)
# The functional runner enters the headless application after boot.
set_property(
    GLOBAL
    PROPERTY DOOM_CPU_SOC.rd32imd-console.UART0_CLKS_PER_BIT "${CACHED_UART_CLKS_PER_BIT}"
)
set_property(GLOBAL PROPERTY DOOM_CPU_INTERPRETER_CONSOLE rd32imd-console)
