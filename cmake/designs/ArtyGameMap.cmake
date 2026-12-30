include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomSoc.cmake")

include("${CMAKE_CURRENT_LIST_DIR}/CachedWindows.cmake")

# Two link views share one hardware map. The bootloader programs the DDR
# image through GAME. The application executes it as its read-only segment.
include("${CMAKE_CURRENT_LIST_DIR}/PowerMeter.cmake")
set(ARTY_GAME_CPU rd32imd-arty-ddr-btb64-skid)
doom_cpu_add_mmio_instance(ddr line_cache 0x20000000 268435456)
get_property(ARTY_GAME_DDR_BASE GLOBAL PROPERTY DOOM_CPU_MMIO.ddr.FIRST)
set(ARTY_GAME_IMAGE_SIZE 8388608)
doom_cpu_add_soc_slice(game ddr 0 ${ARTY_GAME_IMAGE_SIZE})
doom_cpu_add_soc_slice(game_data ddr 0x02000000 8388608 RTL_INSTANCE sram0)
# Boot and runtime names for the exact same physical allocation.
doom_cpu_add_soc_alias(game_code game rom0)
doom_cpu_add_soc_alias(scratch arty_sram scratch)
doom_cpu_add_soc_alias(console_uart uart0 uart0)
doom_cpu_add_soc_alias(stream_uart uart0 uart0)
doom_cpu_add_mmio_instance(perf perf_counters 0x40000080 32)
doom_cpu_add_mmio_instance(lcd pico_lcd 0x400000a0 16)
doom_cpu_add_mmio_instance(irq_timer irq_timer 0x400000c0 32)
doom_cpu_add_mmio_instance(inputs input_levels 0x400000f0 4)
set(CACHED_INPUT_BITS 9)
set_property(GLOBAL APPEND PROPERTY DOOM_CPU_MMIO.inputs.SYMBOLS "INPUTS_BITS=${CACHED_INPUT_BITS}")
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
get_property(base_windows GLOBAL PROPERTY DOOM_CPU_MAP.arty.WINDOWS)
doom_cpu_cached_windows(arty_console ${base_windows} irq_timer inputs)
doom_cpu_add_mmio_instance(ethernet mii_mac 0x40000100 16)
set_property(
    GLOBAL
    PROPERTY
        DOOM_CPU_MMIO.ethernet.SYMBOLS
            "ETHERNET_RX_LENGTH=0"
            "ETHERNET_RX_DATA=4"
            "ETHERNET_TX_SPACE=8"
            "ETHERNET_TX_DATA=12"
)
doom_cpu_add_soc_alias(stream_timer irq_timer irq_timer)
doom_cpu_cached_windows(arty_stream ${base_windows} irq_timer inputs ethernet)
doom_cpu_cached_windows(arty_net ${base_windows} irq_timer inputs ethernet)
set(ARTY_FLASH_OFFSET 4194304)
set(ARTY_FLASH_MAGIC 0x31304452)
set(ARTY_FLASH_BYTES 16777216)
doom_cpu_add_mmio_instance(flash flash_reader 0x30000000 ${ARTY_FLASH_BYTES})
# Keep the entire game slot, including its header, below the network slot.
set(ARTY_NET_FLASH_OFFSET 13631488)
math(EXPR ARTY_NET_FLASH_LIMIT "${ARTY_FLASH_BYTES} - ${ARTY_NET_FLASH_OFFSET} - 16")
math(EXPR game_end "${ARTY_FLASH_OFFSET} + 16 + ${ARTY_GAME_IMAGE_SIZE}")
if(game_end GREATER ARTY_NET_FLASH_OFFSET OR ARTY_NET_FLASH_LIMIT LESS 4)
    message(FATAL_ERROR "Arty boot slots overlap or exceed flash")
endif()
doom_cpu_add_soc_alias(net_flash flash flash)
function(_arty_boot_slot view offset limit)
    set_property(
        GLOBAL
        PROPERTY
            DOOM_CPU_MMIO.${view}.SYMBOLS
                "FLASH_OFFSET=${offset}"
                "FLASH_LIMIT=${limit}"
                "FLASH_MAGIC=${ARTY_FLASH_MAGIC}"
                "FLASH_RECOVERY=128"
    )
endfunction()
_arty_boot_slot(flash ${ARTY_FLASH_OFFSET} ${ARTY_GAME_IMAGE_SIZE})
_arty_boot_slot(net_flash ${ARTY_NET_FLASH_OFFSET} ${ARTY_NET_FLASH_LIMIT})
doom_cpu_cached_windows(arty_flash ${base_windows} irq_timer inputs flash)
doom_cpu_cached_windows(
    arty_flash_net
    ${base_windows}
    irq_timer
    inputs
    flash
    ethernet
)
doom_cpu_cached_windows(
    arty_flash_stream
    ${base_windows}
    irq_timer
    inputs
    flash
    ethernet
)
doom_cpu_cached_windows(
    arty_power
    ${base_windows}
    irq_timer
    inputs
    flash
    ethernet
    meter
)
doom_cpu_add_mmio_instance(sd sd_spi 0x40000110 16)
set_property(
    GLOBAL
    APPEND
    PROPERTY DOOM_CPU_MMIO.sd.SYMBOLS "SD_DATA=0" "SD_CONTROL=8" "SD_DIVIDER=12"
)
get_property(power_windows GLOBAL PROPERTY DOOM_CPU_MAP.arty_power.WINDOWS)
doom_cpu_cached_windows(arty_storage ${power_windows} sd)
block()
    set(header "")
    # Keep the interrupt-driven driver interface local to the console view.
    get_property(uart_status GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.uart.STATUS)
    list(TRANSFORM uart_status PREPEND "IRQ_UART_")
    set(sources TIMER UART_RX UART_TX UART_ERROR)
    function(_arty_uart_symbols name depth)
        set_property(
            GLOBAL
            APPEND
            PROPERTY
                DOOM_CPU_MMIO.${name}.SYMBOLS
                    "IRQ_UART_RX_DEPTH=${depth}"
                    "IRQ_UART_RX_TRIGGER=${CACHED_CONSOLE_RX_TRIGGER}"
                    "IRQ_UART_TX_DEPTH=${CACHED_CONSOLE_TX_DEPTH}"
                    "IRQ_UART_TX_TRIGGER=${CACHED_CONSOLE_TX_TRIGGER}"
                    "IRQ_UART_CLKS_PER_BIT=${CACHED_UART_CLKS_PER_BIT}"
                    ${uart_status}
        )
    endfunction()
    _arty_uart_symbols(console_uart ${CACHED_CONSOLE_RX_DEPTH})
    _arty_uart_symbols(stream_uart ${CACHED_STREAM_RX_DEPTH})
    function(_arty_interrupts timer)
        set(header "")
        set_property(
            GLOBAL
            APPEND
            PROPERTY DOOM_CPU_MMIO.${timer}.SYMBOLS "IRQ_TIMER_HZ=${CACHED_CPU_HZ}"
        )
        foreach(source IN LISTS sources)
            list(FIND sources "${source}" bit)
            math(EXPR mask "1 << ${bit}")
            string(APPEND header "localparam integer IRQ_${source}_BIT = ${bit};\n")
            set_property(
                GLOBAL
                APPEND
                PROPERTY DOOM_CPU_MMIO.${timer}.SYMBOLS "IRQ_${source}=${mask}"
            )
            set_property(
                GLOBAL
                APPEND
                PROPERTY DOOM_CPU_MMIO.${timer}.SYMBOLS "IRQ_${source}_LINE=${bit}"
            )
        endforeach()
        if(NOT ETHERNET_RX IN_LIST sources)
            string(APPEND header "localparam integer IRQ_ETHERNET_RX_BIT = -1;\n")
        endif()
        list(LENGTH sources count)
        set_property(
            GLOBAL
            APPEND
            PROPERTY DOOM_CPU_MMIO.${timer}.SYMBOLS "IRQ_LINE_COUNT=${count}"
        )
        string(APPEND header "localparam integer IRQ_SOURCE_COUNT = ${count} - 1;\n")
        foreach(map IN LISTS ARGN)
            set_property(GLOBAL PROPERTY DOOM_CPU_MAP.${map}.INTERRUPTS "${header}")
        endforeach()
    endfunction()
    _arty_interrupts(
        irq_timer
        arty
        arty_console
        arty_flash
        arty_net
        arty_flash_net
    )
    list(APPEND sources ETHERNET_RX)
    _arty_interrupts(stream_timer arty_stream arty_flash_stream arty_power arty_storage)
endblock()
