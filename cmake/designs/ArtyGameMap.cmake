include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomSoc.cmake")

include("${CMAKE_CURRENT_LIST_DIR}/CachedWindows.cmake")

# Two link views share one hardware map. The bootloader programs the DDR
# image through GAME. The application executes it as its read-only segment.
set(ARTY_GAME_CPU rd32imd-arty-ddr-btb64)
doom_cpu_add_mmio_instance(ddr arty_cache 0x20000000 268435456)
get_property(ARTY_GAME_DDR_BASE GLOBAL PROPERTY DOOM_CPU_MMIO.ddr.FIRST)
set(ARTY_GAME_IMAGE_SIZE 8388608)
doom_cpu_add_soc_slice(game ddr 0 ${ARTY_GAME_IMAGE_SIZE})
doom_cpu_add_soc_slice(game_data ddr 0x02000000 8388608 RTL_INSTANCE sram0)
# Boot and runtime names for the exact same physical allocation.
doom_cpu_add_soc_alias(game_code game rom0)
doom_cpu_add_soc_alias(scratch arty_sram scratch)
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
