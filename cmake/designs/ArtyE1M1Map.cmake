include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomSoc.cmake")

include("${CMAKE_CURRENT_LIST_DIR}/CachedWindows.cmake")

# Two link views share one hardware map. The bootloader programs the DDR
# image through GAME. The application executes it as its read-only segment.
set(ARTY_E1M1_CPU rd32imd-arty-ddr)
doom_cpu_add_mmio_instance(ddr arty_cache 0x20000000 268435456)
get_property(ARTY_E1M1_DDR_BASE GLOBAL PROPERTY DOOM_CPU_MMIO.ddr.FIRST)
set(ARTY_E1M1_IMAGE_SIZE 8388608)
doom_cpu_add_soc_slice(game ddr 0 ${ARTY_E1M1_IMAGE_SIZE})
doom_cpu_add_soc_slice(e1m1_data ddr 0x02000000 8388608 RTL_INSTANCE sram0)
# Boot and runtime names for the exact same physical allocation.
doom_cpu_add_mmio_instance(
    e1m1_code
    arty_cache
    ${ARTY_E1M1_DDR_BASE}
    ${ARTY_E1M1_IMAGE_SIZE}
    RTL_INSTANCE rom0
)
doom_cpu_add_mmio_instance(perf arty_perf 0x40000080 32)
doom_cpu_add_mmio_instance(lcd pico_lcd 0x400000a0 16)
doom_cpu_add_mmio_instance(graphics sram 0x10040000 262144)
doom_cpu_cached_windows(
    arty
    rom0
    arty_sram
    graphics
    ddr
    uart0
    tp1
    perf
    lcd
)

doom_cpu_add_soc_config(
    rd32imd-arty-boot
    FIRMWARE_ONLY
    CORE ${ARTY_E1M1_CPU}
    BSP rd32i-base
    ROM_REGION rom0
    STACK_REGION arty_sram
    MEMORIES rom0 arty_sram game
    PERIPHERALS uart0
)
# The loader jumps to the guest and never returns. DEMO1 can reclaim its
# SRAM for the stack. Keep the DDR data window under its existing SRAM0 ID.
get_property(scratch_base GLOBAL PROPERTY DOOM_CPU_SOC.rd32imd-arty-boot.WINDOW.SRAM0.BASE)
get_property(scratch_size GLOBAL PROPERTY DOOM_CPU_SOC.rd32imd-arty-boot.WINDOW.SRAM0.SIZE)
doom_cpu_add_mmio_instance(scratch sram ${scratch_base} ${scratch_size})

function(_doom_cpu_e1m1_application profile stack)
    set(memories e1m1_code e1m1_data graphics)
    if(NOT stack IN_LIST memories)
        list(APPEND memories ${stack})
    endif()
    doom_cpu_add_soc_config(
        ${profile}
        FIRMWARE_ONLY
        CORE ${ARTY_E1M1_CPU}
        BSP headless
        ROM_REGION e1m1_code
        DATA_REGION e1m1_data
        STACK_REGION ${stack}
        MEMORIES ${memories}
        PERIPHERALS uart0 perf ${ARGN}
    )
endfunction()
_doom_cpu_e1m1_application(rd32imd-e1m1 e1m1_data)
_doom_cpu_e1m1_application(rd32imd-e1m1-tp1 e1m1_data tp1)
_doom_cpu_e1m1_application(rd32imd-demo1 scratch)
_doom_cpu_e1m1_application(rd32imd-demo1-tp1 scratch tp1)
_doom_cpu_e1m1_application(rd32imd-demo1-lcd scratch tp1 lcd)
