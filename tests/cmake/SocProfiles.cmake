cmake_minimum_required(VERSION 3.28)
include("${CMAKE_CURRENT_LIST_DIR}/../../cmake/Design.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../../cmake/designs/RiscDoomSoc.cmake")

# Two instances may share an IP block. Only disjoint windows can coexist.
doom_cpu_add_mmio_instance(uart1 uart 0x40000008 8)
if(CHECK_OVERLAP)
    doom_cpu_add_mmio_instance(alias0 uart 0x40000004 4)
    doom_cpu_add_soc_config(overlap CORE rd32i PERIPHERALS ${base_peripherals} alias0)
    return()
endif()

doom_cpu_add_soc_config(bare CORE rd32i)
doom_cpu_resolve_design(risc_doom_soc bare bare)
doom_cpu_add_soc_config(pair CORE rd32i PERIPHERALS ${base_peripherals} uart1)
doom_cpu_resolve_design(risc_doom_soc pair pair)
file(REAL_PATH "${CMAKE_CURRENT_LIST_DIR}/../../rtl/peripherals/uart/uart.v" uart)
if(uart IN_LIST bare_SOURCES OR bare_PARAMETERS OR NOT uart IN_LIST pair_SOURCES
    OR NOT "UART0_BASE=1073741824" IN_LIST pair_PARAMETERS
    OR NOT "UART1_BASE=1073741832" IN_LIST pair_PARAMETERS)
    message(FATAL_ERROR "SoC profile resolved incorrect RTL or address parameters")
endif()

# Switching core profiles preserves the peripheral map and forwards core options.
doom_cpu_add_soc_core(test_core BLOCKS risc_doom_core DEFINES SOC_TEST_FEATURE)
doom_cpu_add_soc_config(other_core CORE test_core ROM_REGION rom0 MEMORIES rom0 sram0 STACK_REGION sram0 PERIPHERALS ${base_peripherals})
doom_cpu_resolve_design(risc_doom_soc other_core other_core)
doom_cpu_resolve_design(risc_doom_soc rd32i-base base)
if(NOT other_core_PARAMETERS STREQUAL base_PARAMETERS
    OR NOT "SOC_TEST_FEATURE" IN_LIST other_core_DEFINES OR base_DEFINES)
    message(FATAL_ERROR "Core profile and peripheral selection must be independent")
endif()

# Firmware gets only the selected windows and uses their configured sizes.
get_property(bare_symbols GLOBAL PROPERTY "DOOM_CPU_SOC.bare.ASM")
get_property(base_symbols GLOBAL PROPERTY "DOOM_CPU_SOC.rd32i-base.ASM")
get_property(rom_size GLOBAL PROPERTY "DOOM_CPU_SOC.rd32i-base.ROM_SIZE")
get_property(uart_clks_per_bit GLOBAL PROPERTY "DOOM_CPU_SOC.rd32i-base.UART0_CLKS_PER_BIT")
if(bare_symbols MATCHES "_BASE|STACK_TOP" OR NOT base_symbols MATCHES "SRAM0_SIZE, 16384"
    OR NOT base_symbols MATCHES "STACK_TOP, SRAM0_BASE")
    message(FATAL_ERROR "Firmware symbols disagree with selected memory map")
endif()
if(NOT base_symbols MATCHES "ROM0_SIZE, ${rom_size}\n"
    OR NOT "UART0_CLKS_PER_BIT=${uart_clks_per_bit}" IN_LIST base_PARAMETERS)
    message(FATAL_ERROR "Simulator ROM size or UART timing disagrees with the SoC profile")
endif()

execute_process(COMMAND "${CMAKE_COMMAND}" -DCHECK_OVERLAP=ON -P "${CMAKE_CURRENT_LIST_FILE}"
    RESULT_VARIABLE status ERROR_VARIABLE reason)
if(status EQUAL 0 OR NOT reason MATCHES "Overlapping MMIO windows")
    message(FATAL_ERROR "Overlapping profile should fail during configuration: ${reason}")
endif()
