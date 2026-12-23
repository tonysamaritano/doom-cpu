include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomSoc.cmake")

# Two link views share one hardware map. The bootloader programs the DDR
# image through GAME. The application executes it as its read-only segment.
set(ARTY_E1M1_CPU rd32imd-load-use-interlocked)
math(EXPR ARTY_E1M1_DDR_BASE "0x20000000")
set(ARTY_E1M1_IMAGE_SIZE 8388608)
doom_cpu_add_mmio_instance(game arty_cache ${ARTY_E1M1_DDR_BASE} ${ARTY_E1M1_IMAGE_SIZE})
doom_cpu_add_mmio_instance(
    e1m1_code
    arty_cache
    ${ARTY_E1M1_DDR_BASE}
    ${ARTY_E1M1_IMAGE_SIZE}
    RTL_INSTANCE rom0
)
doom_cpu_add_mmio_instance(e1m1_data arty_cache 0x22000000 8388608 RTL_INSTANCE sram0)
doom_cpu_add_mmio_instance(perf arty_perf 0x40000080 32)
doom_cpu_add_mmio_instance(graphics sram 0x10040000 262144)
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
function(_doom_cpu_e1m1_application profile)
    doom_cpu_add_soc_config(
        ${profile}
        FIRMWARE_ONLY
        CORE ${ARTY_E1M1_CPU}
        BSP headless
        ROM_REGION e1m1_code
        STACK_REGION e1m1_data
        MEMORIES e1m1_code e1m1_data graphics
        PERIPHERALS uart0 perf ${ARGN}
    )
endfunction()
_doom_cpu_e1m1_application(rd32imd-e1m1)
_doom_cpu_e1m1_application(rd32imd-e1m1-tp1 tp1)
