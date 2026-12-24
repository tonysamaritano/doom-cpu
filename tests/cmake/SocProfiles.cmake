cmake_minimum_required(VERSION 3.28)
include("${CMAKE_CURRENT_LIST_DIR}/../../cmake/Design.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../../cmake/designs/RiscDoomSoc.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../../cmake/designs/ArtyA7.cmake")

if(CHECK_MISSING_DATA_REGION OR CHECK_WRITABLE_ROM)
    set(data missing)
    if(CHECK_WRITABLE_ROM)
        set(data rom0)
    endif()
    doom_cpu_add_soc_config(
        bad_data
        CORE rd32i
        MEMORIES rom0 sram0
        ROM_REGION rom0
        STACK_REGION sram0
        DATA_REGION ${data}
    )
    return()
endif()
if(CHECK_UNSUPPORTED_RTL_INSTANCE)
    doom_cpu_add_mmio_instance(uart1 uart 0x40000008 8)
    doom_cpu_add_soc_config(pair CORE rd32i PERIPHERALS ${base_peripherals} uart1)
    return()
endif()
if(CHECK_WRONG_RTL_BLOCK)
    doom_cpu_add_mmio_instance(wrong_uart spi 0x40000010 8 RTL_INSTANCE uart0)
    doom_cpu_add_soc_config(wrong_block CORE rd32i PERIPHERALS wrong_uart)
    return()
endif()
if(CHECK_UNKNOWN_INSTANCE_PARAMETER)
    doom_cpu_add_mmio_instance(
        bad_uart
        uart
        0x40000000
        8
        RTL_INSTANCE uart0
        PARAMETERS TEST_UNKNOWN_PARAMETER=1
    )
    doom_cpu_add_soc_config(bad_uart_parameter CORE rd32i PERIPHERALS bad_uart)
    return()
endif()
if(CHECK_UNKNOWN_CORE_PARAMETER)
    doom_cpu_add_core_profile(bad_core_parameter PARAMETERS TEST_UNKNOWN_PARAMETER=1)
    doom_cpu_add_soc_config(bad_core_override CORE bad_core_parameter)
    return()
endif()
if(CHECK_UNKNOWN_EXTENSION)
    doom_cpu_add_core_profile(bad_extension EXTENSIONS missing)
    return()
endif()
if(CHECK_UNKNOWN_MICROARCH)
    doom_cpu_add_core_profile(bad_microarch MICROARCH missing=serial)
    return()
endif()
if(CHECK_ILLEGAL_MICROARCH_VALUE)
    doom_cpu_add_core_profile(bad_microarch MICROARCH fetch=midway)
    return()
endif()
if(CHECK_MISSING_MICROARCH_BLOCK)
    doom_cpu_add_core_profile(bad_microarch MICROARCH icache_index_bits=9)
    return()
endif()
if(CHECK_UNSATISFIED_MICROARCH_REQUIRES)
    doom_cpu_add_core_microarch(
        test_knob
        DEFINE SOC_TEST_KNOB
        VALUES slow fast
        DEFAULT fast
        REQUIRES fetch=serial
    )
    doom_cpu_add_core_profile(valid_microarch MICROARCH test_knob=slow fetch=serial)
    doom_cpu_add_core_profile(bad_microarch MICROARCH test_knob=slow)
    return()
endif()
if(CHECK_DUPLICATE_MICROARCH_SELECTION)
    doom_cpu_add_core_profile(bad_microarch MICROARCH fetch=serial fetch=pipelined)
    return()
endif()
if(CHECK_MICROARCH_PARAMETER_OVERRIDE)
    doom_cpu_add_core_profile(bad_microarch PARAMETERS DATA_OUTSTANDING=1)
    return()
endif()
if(CHECK_MISSING_ENABLE)
    doom_cpu_register_soc_rtl_instances(uart1=uart)
    return()
endif()
if(CHECK_BAD_LINT)
    include("${CMAKE_CURRENT_LIST_DIR}/../../cmake/flows/simulation/VerilatorOptions.cmake")
    # Bypass SoC registration to exercise lint independently of the manifest checks.
    get_property(core_blocks GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.rd32i.BLOCKS")
    get_property(core_defines GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.rd32i.DEFINES")
    doom_cpu_add_design_config(
        DESIGN risc_doom_soc
        NAME bad_lint
        DEPENDS ${core_blocks}
        DEFINES ${core_defines}
        PARAMETERS UART0_TEST_UNKNOWN_PARAMETER=1
    )
    doom_cpu_resolve_design(risc_doom_soc bad_lint design)
    doom_cpu_verilator_lint_command(design "${VERILATOR}" "${WORK}" lint)
    execute_process(
        COMMAND ${lint}
        RESULT_VARIABLE status
        ERROR_VARIABLE reason
        OUTPUT_VARIABLE output
    )
    if(
        NOT status MATCHES "^[1-9][0-9]*$"
        OR NOT reason
            MATCHES
            "Parameters from the command line were not found in the design: UART0_TEST_UNKNOWN_PARAMETER"
    )
        message(
            FATAL_ERROR
            "Expected Verilator to reject the unknown UART parameter (${status}): ${output}${reason}"
        )
    endif()
    return()
endif()
if(CHECK_OVERLAP)
    doom_cpu_add_mmio_instance(alias0 uart 0x40000004 4 RTL_INSTANCE uart0)
    doom_cpu_add_soc_config(overlap CORE rd32i PERIPHERALS ${base_peripherals} alias0)
    return()
endif()
if(CHECK_DUPLICATE_RTL_INSTANCE)
    doom_cpu_add_mmio_instance(alternate_uart0 uart 0x40000010 8 RTL_INSTANCE uart0)
    doom_cpu_add_soc_config(duplicate CORE rd32i PERIPHERALS ${base_peripherals} alternate_uart0)
    return()
endif()
if(CHECK_FEATURE)
    set(key "DOOM_CPU_CORE_EXTENSION.${CHECK_FEATURE}")
    get_property(feature GLOBAL PROPERTY "${key}.MATTR")
    get_property(define GLOBAL PROPERTY "${key}.DEFINE")
    get_property(blocks GLOBAL PROPERTY "${key}.BLOCKS")
    if(CHECK_FEATURE_MISMATCH STREQUAL "compiler")
        _doom_cpu_check_core_features(bad_core "+${feature}" "" "${blocks}")
    elseif(CHECK_FEATURE_MISMATCH STREQUAL "rtl")
        _doom_cpu_check_core_features(bad_core "+${feature},-${feature}" "${define}=0" "${blocks}")
    else()
        _doom_cpu_check_core_features(bad_core "+${feature}" "${define}" "risc_doom_core")
    endif()
    return()
endif()
if(CHECK_DUMMY_EXTENSION)
    doom_cpu_add_rtl_block(NAME test_extension SOURCES "../../rtl/memory/instruction_cache.v")
    doom_cpu_add_core_extension(
        test_extension
        MATTR future
        DEFINE SOC_TEST_FEATURE
        BLOCKS test_extension
    )
    doom_cpu_add_core_profile(test_core EXTENSIONS test_extension)
    doom_cpu_add_soc_config(
        other_core
        CORE test_core
        ROM_REGION rom0
        MEMORIES rom0 sram0
        STACK_REGION sram0
        PERIPHERALS ${base_peripherals}
    )
    doom_cpu_resolve_design(risc_doom_core test_core core)
    doom_cpu_resolve_design(risc_doom_soc other_core soc)
    doom_cpu_resolve_design(risc_doom_soc rd32i-base base)
    set(expected_defines SOC_TEST_FEATURE ${base_DEFINES})
    get_property(mattr GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.test_core.MATTR")
    get_property(march GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.test_core.MARCH")
    get_property(blocks GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.test_core.BLOCKS")
    file(
        REAL_PATH "${CMAKE_CURRENT_LIST_DIR}/../../rtl/memory/instruction_cache.v"
        extension_source
    )
    if(
        NOT mattr STREQUAL "+future"
        OR NOT march STREQUAL "rd32i+future"
        OR NOT "test_extension" IN_LIST blocks
        OR NOT extension_source IN_LIST core_SOURCES
        OR NOT extension_source IN_LIST soc_SOURCES
        OR extension_source IN_LIST base_SOURCES
        OR NOT core_DEFINES STREQUAL expected_defines
        OR NOT core_DEFINES STREQUAL soc_DEFINES
        OR NOT soc_PARAMETERS STREQUAL base_PARAMETERS
    )
        message(FATAL_ERROR "Dummy extension did not propagate to the core, SoC, and compiler")
    endif()
    return()
endif()

doom_cpu_add_soc_config(bare CORE rd32i)
doom_cpu_resolve_design(risc_doom_soc bare bare)
doom_cpu_resolve_design(risc_doom_soc rd32i-base base)
file(REAL_PATH "${CMAKE_CURRENT_LIST_DIR}/../../rtl/peripherals/uart/uart.v" uart)
if(
    uart IN_LIST bare_SOURCES
    OR bare_PARAMETERS
    OR NOT uart IN_LIST base_SOURCES
    OR NOT "UART0_BASE=1073741824" IN_LIST base_PARAMETERS
)
    message(FATAL_ERROR "SoC profile resolved incorrect RTL or address parameters")
endif()

doom_cpu_resolve_design(arty_a7 rd32imd-arty arty)
doom_cpu_resolve_design(risc_doom_soc rd32imd-load-use-interlocked-index-bench indexed)
get_property(arty_bytes GLOBAL PROPERTY DOOM_CPU_SOC.rd32imd-arty.STACK_SIZE)
if(
    NOT arty_DEFINES STREQUAL indexed_DEFINES
    OR NOT "RISC_DOOM_UARCH_LOAD_USE=0" IN_LIST arty_DEFINES
    OR NOT "RISC_DOOM_UARCH_LOAD_BYPASS=1" IN_LIST arty_DEFINES
    OR NOT "CLOCK_MHZ=${ARTY_A7_RD32IMD_CLOCK_MHZ}" IN_LIST arty_PARAMETERS
    OR NOT "SRAM0_MASK=4294901760" IN_LIST arty_PARAMETERS
    OR NOT arty_bytes EQUAL 65536
)
    message(FATAL_ERROR "Arty and indexed runner disagree on the interlocked core or board map")
endif()

doom_cpu_resolve_design(risc_doom_core rd32im-icache cache_core)
doom_cpu_resolve_design(risc_doom_soc rd32im-icache-base cache_soc)
file(REAL_PATH "${CMAKE_CURRENT_LIST_DIR}/../../rtl/memory/instruction_cache.v" cache_source)
if(
    cache_core_PARAMETERS
    OR NOT "RISC_DOOM_UARCH_ICACHE_INDEX_BITS=9" IN_LIST cache_core_DEFINES
    OR NOT cache_core_DEFINES STREQUAL cache_soc_DEFINES
    OR NOT cache_soc_PARAMETERS STREQUAL base_PARAMETERS
    OR NOT cache_source IN_LIST cache_core_SOURCES
    OR NOT cache_source IN_LIST cache_soc_SOURCES
    OR cache_source IN_LIST base_SOURCES
)
    message(FATAL_ERROR "I-cache source and parameters must reach the selected core and SoC")
endif()

doom_cpu_resolve_design(risc_doom_core default i_core)
doom_cpu_resolve_design(risc_doom_core rd32im im_core)
doom_cpu_resolve_design(risc_doom_soc rd32im-base im_soc)
if(
    NOT im_soc_PARAMETERS STREQUAL base_PARAMETERS
    OR NOT im_soc_DEFINES STREQUAL im_core_DEFINES
    OR NOT "RISC_DOOM_ENABLE_MULDIV" IN_LIST im_core_DEFINES
    OR "RISC_DOOM_ENABLE_MULDIV" IN_LIST i_core_DEFINES
)
    message(
        FATAL_ERROR
        "Selecting M must consistently enable the same feature without changing the SoC map"
    )
endif()
foreach(source IN ITEMS risc_doom_muldiv.v risc_doom_muldiv_decode.v)
    file(REAL_PATH "${CMAKE_CURRENT_LIST_DIR}/../../rtl/cores/risc_doom/${source}" path)
    if(
        path IN_LIST i_core_SOURCES
        OR path IN_LIST base_SOURCES
        OR NOT path IN_LIST im_core_SOURCES
        OR NOT path IN_LIST im_soc_SOURCES
    )
        message(FATAL_ERROR "M RTL source selection disagrees with the core feature: ${source}")
    endif()
endforeach()

# Firmware gets only the selected windows and uses their configured sizes.
get_property(bare_symbols GLOBAL PROPERTY "DOOM_CPU_SOC.bare.ASM")
get_property(base_symbols GLOBAL PROPERTY "DOOM_CPU_SOC.rd32i-base.ASM")
get_property(rom_size GLOBAL PROPERTY "DOOM_CPU_SOC.rd32i-base.ROM_SIZE")
get_property(uart_clks_per_bit GLOBAL PROPERTY "DOOM_CPU_SOC.rd32i-base.UART0_CLKS_PER_BIT")
if(
    bare_symbols MATCHES "_BASE|STACK_TOP"
    OR NOT base_symbols MATCHES "SRAM0_SIZE, 16384"
    OR NOT base_symbols MATCHES "STACK_TOP, SRAM0_BASE"
)
    message(FATAL_ERROR "Firmware symbols disagree with selected memory map")
endif()
if(
    NOT base_symbols MATCHES "ROM0_SIZE, ${rom_size}\n"
    OR NOT "UART0_CLKS_PER_BIT=${uart_clks_per_bit}" IN_LIST base_PARAMETERS
)
    message(FATAL_ERROR "Simulator ROM size or UART timing disagrees with the SoC profile")
endif()

# Larger memory windows retain the existing RTL instance and firmware symbol names.
doom_cpu_resolve_design(risc_doom_soc rd32im-doom doom)
get_property(doom_symbols GLOBAL PROPERTY "DOOM_CPU_SOC.rd32im-doom.ASM")
get_property(doom_rom_bytes GLOBAL PROPERTY "DOOM_CPU_SOC.rd32im-doom.ROM_SIZE")
get_property(doom_sram_bytes GLOBAL PROPERTY "DOOM_CPU_SOC.rd32im-doom.STACK_SIZE")
foreach(ip IN ITEMS peripherals/spi/spi peripherals/dma/tx_dma peripherals/dma/tx_mmio_arbiter)
    file(REAL_PATH "${CMAKE_CURRENT_LIST_DIR}/../../rtl/${ip}.v" path)
    if(NOT path IN_LIST doom_SOURCES OR path IN_LIST im_soc_SOURCES OR path IN_LIST base_SOURCES)
        message(FATAL_ERROR "Incorrect optional peripheral elaboration: ${ip}")
    endif()
endforeach()
# A UART-only transmitter can select DMA without elaborating SPI, and a
# software-driven SPI profile needs no DMA source.
foreach(peripheral IN ITEMS dma0 spi0)
    doom_cpu_add_soc_config(
        test-${peripheral}
        CORE rd32i
        ROM_REGION rom0
        STACK_REGION sram0
        MEMORIES rom0 sram0
        PERIPHERALS uart0 ${peripheral}
    )
    doom_cpu_resolve_design(risc_doom_soc test-${peripheral} partial)
    file(REAL_PATH "${CMAKE_CURRENT_LIST_DIR}/../../rtl/peripherals/spi/spi.v" spi_path)
    file(REAL_PATH "${CMAKE_CURRENT_LIST_DIR}/../../rtl/peripherals/dma/tx_dma.v" dma_path)
    if(
        (
            peripheral STREQUAL "dma0"
            AND (spi_path IN_LIST partial_SOURCES OR NOT dma_path IN_LIST partial_SOURCES)
        )
        OR (
            peripheral STREQUAL "spi0"
            AND (dma_path IN_LIST partial_SOURCES OR NOT spi_path IN_LIST partial_SOURCES)
        )
    )
        message(FATAL_ERROR "SPI and DMA must be independently selectable in ${peripheral}")
    endif()
endforeach()
if(
    NOT "SPI0_BASE=1073741840" IN_LIST doom_PARAMETERS
    OR NOT "DMA0_BASE=1073741856" IN_LIST doom_PARAMETERS
    OR NOT doom_DEFINES STREQUAL im_soc_DEFINES
    OR NOT "DMA0_MASK=4294967264" IN_LIST doom_PARAMETERS
    OR NOT "ROM0_MASK=4290772992" IN_LIST doom_PARAMETERS
    OR NOT "SRAM0_MASK=4294443008" IN_LIST doom_PARAMETERS
    OR NOT doom_rom_bytes EQUAL 4194304
    OR NOT doom_sram_bytes EQUAL 524288
    OR NOT doom_symbols MATCHES "ROM0_SIZE, 4194304\n"
    OR NOT doom_symbols MATCHES "SRAM0_SIZE, 524288\n"
    OR NOT doom_symbols MATCHES "DMA0_SIZE, 32\n"
)
    message(
        FATAL_ERROR
        "Doom profile must select the RD32IM core and the expected ROM0, SRAM0, SPI0 and DMA0 windows"
    )
endif()

set(index_bench_memory_parameters
    ${bare_PARAMETERS}
    ENABLE_ROM0=1
    ROM0_BASE=0
    ROM0_MASK=4286578688
    ENABLE_SRAM0=1
    SRAM0_BASE=268435456
    SRAM0_MASK=4286578688
)
foreach(core IN ITEMS rd32i rd32im rd32imd)
    set(profile "${core}-index-bench")
    doom_cpu_resolve_design(risc_doom_soc "${profile}" index_bench)
    get_property(index_bench_core GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.CORE")
    get_property(index_bench_bsp GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.BSP")
    get_property(index_bench_instances GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.INSTANCES")
    get_property(index_bench_rom_bytes GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.ROM_SIZE")
    get_property(index_bench_sram_bytes GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.STACK_SIZE")
    get_property(core_defines GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${core}.DEFINES")
    if(
        NOT index_bench_core STREQUAL core
        OR NOT index_bench_DEFINES STREQUAL core_defines
        OR NOT index_bench_instances STREQUAL "rom0;sram0"
        OR NOT index_bench_bsp STREQUAL "headless"
        OR NOT index_bench_rom_bytes EQUAL 8388608
        OR NOT index_bench_sram_bytes EQUAL 8388608
        OR NOT index_bench_PARAMETERS STREQUAL index_bench_memory_parameters
    )
        message(
            FATAL_ERROR
            "${profile} must select ${core}, 8 MiB each of ROM and SRAM, and no peripherals"
        )
    endif()
    foreach(ip IN ITEMS uart/uart spi/spi dma/tx_dma dma/tx_mmio_arbiter)
        file(REAL_PATH "${CMAKE_CURRENT_LIST_DIR}/../../rtl/peripherals/${ip}.v" path)
        if(path IN_LIST index_bench_SOURCES)
            message(FATAL_ERROR "${profile} must omit peripheral RTL: ${ip}")
        endif()
    endforeach()
endforeach()

execute_process(
    COMMAND "${CMAKE_COMMAND}" -DCHECK_OVERLAP=ON -P "${CMAKE_CURRENT_LIST_FILE}"
    RESULT_VARIABLE status
    ERROR_VARIABLE reason
)
if(status EQUAL 0 OR NOT reason MATCHES "Overlapping MMIO windows")
    message(FATAL_ERROR "Overlapping profile should fail during configuration: ${reason}")
endif()
execute_process(
    COMMAND "${CMAKE_COMMAND}" -DCHECK_UNSUPPORTED_RTL_INSTANCE=ON -P "${CMAKE_CURRENT_LIST_FILE}"
    RESULT_VARIABLE status
    ERROR_VARIABLE reason
)
if(status EQUAL 0 OR NOT reason MATCHES "Unsupported RTL instance 'uart1'")
    message(FATAL_ERROR "The pair profile should reject uart1 during configuration: ${reason}")
endif()
execute_process(
    COMMAND "${CMAKE_COMMAND}" -DCHECK_WRONG_RTL_BLOCK=ON -P "${CMAKE_CURRENT_LIST_FILE}"
    RESULT_VARIABLE status
    ERROR_VARIABLE reason
)
if(status EQUAL 0 OR NOT reason MATCHES "RTL instance 'uart0' belongs to block 'uart'")
    message(
        FATAL_ERROR
        "Selecting the wrong block for uart0 should fail during configuration: ${reason}"
    )
endif()
foreach(
    case
    IN
    ITEMS
        "CHECK_UNKNOWN_INSTANCE_PARAMETER|Unknown SoC top parameter 'UART0_TEST_UNKNOWN_PARAMETER'"
        "CHECK_UNKNOWN_CORE_PARAMETER|Unknown SoC top parameter 'CORE_TEST_UNKNOWN_PARAMETER'"
        "CHECK_MISSING_ENABLE|SoC top must expose ENABLE_UART1"
)
    string(REPLACE "|" ";" case "${case}")
    list(GET case 0 check)
    list(GET case 1 diagnostic)
    execute_process(
        COMMAND "${CMAKE_COMMAND}" "-D${check}=ON" -P "${CMAKE_CURRENT_LIST_FILE}"
        RESULT_VARIABLE status
        ERROR_VARIABLE reason
    )
    if(status EQUAL 0 OR NOT reason MATCHES "${diagnostic}")
        message(FATAL_ERROR "${check} should fail during configuration: ${reason}")
    endif()
endforeach()
execute_process(
    COMMAND "${CMAKE_COMMAND}" -DCHECK_DUPLICATE_RTL_INSTANCE=ON -P "${CMAKE_CURRENT_LIST_FILE}"
    RESULT_VARIABLE status
    ERROR_VARIABLE reason
)
if(status EQUAL 0 OR NOT reason MATCHES "Multiple windows select RTL instance 'uart0'")
    message(
        FATAL_ERROR
        "Duplicate RTL instance selection should fail during configuration: ${reason}"
    )
endif()
execute_process(
    COMMAND "${CMAKE_COMMAND}" -DCHECK_DUMMY_EXTENSION=ON -P "${CMAKE_CURRENT_LIST_FILE}"
    RESULT_VARIABLE status
    ERROR_VARIABLE reason
)
if(NOT status EQUAL 0)
    message(FATAL_ERROR "Dummy extension registration failed: ${reason}")
endif()
get_property(extensions GLOBAL PROPERTY DOOM_CPU_CORE_EXTENSIONS)
foreach(extension IN LISTS extensions)
    get_property(feature GLOBAL PROPERTY "DOOM_CPU_CORE_EXTENSION.${extension}.MATTR")
    foreach(mismatch IN ITEMS compiler rtl sources)
        execute_process(
            COMMAND
                "${CMAKE_COMMAND}" "-DCHECK_FEATURE=${extension}"
                "-DCHECK_FEATURE_MISMATCH=${mismatch}" -P "${CMAKE_CURRENT_LIST_FILE}"
            RESULT_VARIABLE status
            ERROR_VARIABLE reason
        )
        if(
            status EQUAL 0
            OR NOT reason MATCHES "SoC core profile 'bad_core'"
            OR NOT reason MATCHES "[+']${feature}[' ]"
        )
            message(
                FATAL_ERROR
                "Expected ${feature} ${mismatch} mismatch to fail registration: ${reason}"
            )
        endif()
    endforeach()
endforeach()

# ISA identity and board composition are independent of explicit microarchitecture choices.
doom_cpu_add_core_profile(test-slow EXTENSIONS m MICROARCH fetch=serial data_outstanding=1)
doom_cpu_add_soc_config(
    test-slow-base
    CORE test-slow
    PERIPHERALS ${base_peripherals}
    MEMORIES rom0 sram0
    STACK_REGION sram0
    ROM_REGION rom0
)
doom_cpu_resolve_design(risc_doom_core test-slow slow_core)
doom_cpu_resolve_design(risc_doom_soc test-slow-base slow_soc)
foreach(field IN ITEMS MARCH MATTR)
    get_property(baseline GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.rd32im.${field}")
    get_property(slow GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.test-slow.${field}")
    if(NOT baseline STREQUAL slow)
        message(FATAL_ERROR "Microarchitecture selection changed firmware ${field}")
    endif()
endforeach()
set(expected_defines
    RISC_DOOM_ENABLE_MULDIV
    RISC_DOOM_UARCH_FETCH=0
    RISC_DOOM_UARCH_FETCH_DEPTH=2
    RISC_DOOM_UARCH_FORWARDING=1
    RISC_DOOM_UARCH_LOAD_BYPASS=1
    RISC_DOOM_UARCH_LOAD_USE=1
    RISC_DOOM_UARCH_LSU_OFFER=1
    RISC_DOOM_UARCH_REDIRECT_OFFER=1
    RISC_DOOM_UARCH_MULTIPLIER=1
    RISC_DOOM_UARCH_DIVIDER=0
    RISC_DOOM_UARCH_BRANCH_PREDICT=1
    RISC_DOOM_UARCH_BRANCH_TARGET_BUFFER=0
    RISC_DOOM_UARCH_DATA_OUTSTANDING=1
    RISC_DOOM_UARCH_ICACHE_INDEX_BITS=0
)
if(
    NOT slow_core_DEFINES STREQUAL expected_defines
    OR NOT slow_soc_DEFINES STREQUAL expected_defines
    OR slow_core_PARAMETERS
    OR NOT slow_soc_PARAMETERS STREQUAL base_PARAMETERS
)
    message(FATAL_ERROR "Microarchitecture defaults and overrides must reach both RTL designs")
endif()

# The two texel generations occupy the same address on separate boards.
doom_cpu_resolve_design(risc_doom_soc rd32imd-tp1-index-bench tp1_board)
doom_cpu_resolve_design(risc_doom_soc rd32imd-tp-index-bench tp0_board)
file(REAL_PATH "${CMAKE_CURRENT_LIST_DIR}/../../rtl/peripherals/texel/texel_pipeline_v1.v" tp1_top)
if(
    NOT "ENABLE_TP1=1" IN_LIST tp1_board_PARAMETERS
    OR NOT "TP1_BASE=1073741888" IN_LIST tp1_board_PARAMETERS
    OR NOT "TP1_MASK=4294967232" IN_LIST tp1_board_PARAMETERS
    OR NOT tp1_top IN_LIST tp1_board_SOURCES
    OR "ENABLE_TP0=1" IN_LIST tp1_board_PARAMETERS
    OR tp1_top IN_LIST tp0_board_SOURCES
)
    message(FATAL_ERROR "Invalid TP1 profile or unexpected TP1 RTL in the TP0 design")
endif()

doom_cpu_resolve_design(arty_a7 rd32imd-arty-tp1 arty_tp1)
get_property(arty_tp1_bytes GLOBAL PROPERTY DOOM_CPU_SOC.rd32imd-arty-tp1.STACK_SIZE)
if(
    NOT arty_tp1_DEFINES STREQUAL arty_DEFINES
    OR NOT "CLOCK_MHZ=${ARTY_A7_RD32IMD_CLOCK_MHZ}" IN_LIST arty_tp1_PARAMETERS
    OR NOT "SRAM0_MASK=4294836224" IN_LIST arty_tp1_PARAMETERS
    OR NOT arty_tp1_bytes EQUAL 131072
    OR NOT "ENABLE_TP1=1" IN_LIST arty_tp1_PARAMETERS
    OR NOT "TP1_BASE=1073741888" IN_LIST arty_tp1_PARAMETERS
    OR NOT "TP1_MASK=4294967232" IN_LIST arty_tp1_PARAMETERS
    OR NOT tp1_top IN_LIST arty_tp1_SOURCES
    OR tp1_top IN_LIST arty_SOURCES
)
    message(FATAL_ERROR "Unexpected Arty TP1 core, clock, memory map or RTL")
endif()

doom_cpu_resolve_design(arty_a7 rd32imd-arty-tp1-25 arty_tp1_25)
list(REMOVE_ITEM arty_tp1_PARAMETERS "CLOCK_MHZ=${ARTY_A7_RD32IMD_CLOCK_MHZ}")
list(APPEND arty_tp1_PARAMETERS "CLOCK_MHZ=25")
if(
    NOT arty_tp1_25_PARAMETERS STREQUAL arty_tp1_PARAMETERS
    OR NOT arty_tp1_25_DEFINES STREQUAL arty_tp1_DEFINES
    OR NOT arty_tp1_25_SOURCES STREQUAL arty_tp1_SOURCES
    OR NOT arty_tp1_25_ROM_PROFILE STREQUAL "rd32imd-arty-tp1"
    OR NOT arty_tp1_ROM_PROFILE STREQUAL arty_tp1_25_ROM_PROFILE
)
    message(FATAL_ERROR "Arty TP1 board variants must differ only in clock frequency")
endif()

# The footage compares arithmetic timing on a single board and ISA.
doom_cpu_resolve_design(risc_doom_soc rd32imd-tp-index-bench video_reference)
list(FILTER video_reference_DEFINES EXCLUDE REGEX "^RISC_DOOM_UARCH_(MULTIPLIER|DIVIDER)=")
get_property(video_profiles GLOBAL PROPERTY DOOM_CPU_INDEX_VIDEO_PROFILES)
set(multiplier_modes 0 1 2)
set(divider_modes 0 0 1)
foreach(profile multiplier divider IN ZIP_LISTS video_profiles multiplier_modes divider_modes)
    doom_cpu_resolve_design(risc_doom_soc "${profile}" video)
    if(
        NOT "RISC_DOOM_UARCH_MULTIPLIER=${multiplier}" IN_LIST video_DEFINES
        OR NOT "RISC_DOOM_UARCH_DIVIDER=${divider}" IN_LIST video_DEFINES
    )
        message(FATAL_ERROR "Unexpected arithmetic mode for ${profile}")
    endif()
    list(FILTER video_DEFINES EXCLUDE REGEX "^RISC_DOOM_UARCH_(MULTIPLIER|DIVIDER)=")
    if(
        NOT video_DEFINES STREQUAL video_reference_DEFINES
        OR NOT video_PARAMETERS STREQUAL video_reference_PARAMETERS
        OR NOT video_SOURCES STREQUAL video_reference_SOURCES
    )
        message(
            FATAL_ERROR
            "${profile} changes the reference board or non-arithmetic core configuration"
        )
    endif()
endforeach()
