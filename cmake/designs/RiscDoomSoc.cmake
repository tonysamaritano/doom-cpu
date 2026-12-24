include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomCore.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/Uart.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/Spi.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/TxDma.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/SramArbiter.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/TexelPipelineV1.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../Soc.cmake")

doom_cpu_add_rtl_block(NAME risc_doom_system SOURCES "../../rtl/soc/risc_doom_system.v")
doom_cpu_add_rtl_block(
    NAME risc_doom_soc
    SOURCES "../../rtl/soc/risc_doom_soc.v"
    DEPENDS risc_doom_system
)
doom_cpu_add_design(NAME risc_doom_soc ROOT risc_doom_soc TOP risc_doom_soc HDL verilog-2005)

doom_cpu_add_rtl_block(NAME sram SOURCES "../../rtl/memory/sram.v" DEPENDS sram_arbiter)
doom_cpu_add_memory_macro(sram BLOCK sram)
doom_cpu_add_rtl_block(NAME external_rom)
doom_cpu_register_soc_rtl_instances(
    rom0=external_rom
    sram0=sram
    uart0=uart
    spi0=spi
    dma0=dma_controller
    tp0=texel_pipeline
    tp1=texel_pipeline_v1
)

doom_cpu_add_mmio_instance(rom0 external_rom 0 16384)
doom_cpu_add_mmio_instance(sram0 sram 0x10000000 16384)
doom_cpu_add_mmio_instance(uart0 uart 0x40000000 8 PARAMETERS CLKS_PER_BIT=16)
set(base_peripherals uart0)
foreach(core IN ITEMS rd32i rd32im rd32imd rd32im-icache)
    doom_cpu_add_soc_config(
        ${core}-base
        CORE ${core}
        BSP rd32i-base
        ROM_REGION rom0
        MEMORIES rom0 sram0
        STACK_REGION sram0
        PERIPHERALS ${base_peripherals}
    )
endforeach()

doom_cpu_add_mmio_instance(arty_sram sram 0x10000000 65536 RTL_INSTANCE sram0)
doom_cpu_add_soc_config(
    rd32imd-arty
    CORE rd32imd-load-use-interlocked
    BSP rd32i-base
    ROM_REGION rom0
    MEMORIES rom0 arty_sram
    STACK_REGION arty_sram
    PERIPHERALS ${base_peripherals}
)

doom_cpu_add_mmio_instance(doom_rom external_rom 0 4194304 RTL_INSTANCE rom0)
doom_cpu_add_mmio_instance(doom_sram sram 0x10000000 524288 RTL_INSTANCE sram0)
doom_cpu_add_mmio_instance(spi0 spi 0x40000010 16 PARAMETERS HALF_PERIOD=2)
doom_cpu_add_mmio_instance(dma0 dma_controller 0x40000020 32)
doom_cpu_add_mmio_instance(tp0 texel_pipeline 0x40000040 32)
doom_cpu_add_mmio_instance(tp1 texel_pipeline_v1 0x40000040 64)
doom_cpu_add_mmio_instance(arty_tp1_sram sram 0x10000000 131072 RTL_INSTANCE sram0)
doom_cpu_add_soc_config(
    rd32imd-arty-tp1
    CORE rd32imd-load-use-interlocked
    BSP rd32i-base
    ROM_REGION rom0
    MEMORIES rom0 arty_tp1_sram
    STACK_REGION arty_tp1_sram
    PERIPHERALS ${base_peripherals} tp1
)
if(BUILD_TESTING)
    doom_cpu_add_soc_config(
        test-tp0
        CORE rd32imd
        BSP rd32i-base
        ROM_REGION doom_rom
        MEMORIES doom_rom doom_sram
        STACK_REGION doom_sram
        PERIPHERALS ${base_peripherals} tp0
    )
endif()
doom_cpu_add_soc_config(
    rd32im-doom
    CORE rd32im
    BSP rd32i-base
    ROM_REGION doom_rom
    MEMORIES doom_rom doom_sram
    STACK_REGION doom_sram
    PERIPHERALS ${base_peripherals} spi0 dma0
)
doom_cpu_add_mmio_instance(index_rom external_rom 0 8388608 RTL_INSTANCE rom0)
doom_cpu_add_mmio_instance(index_sram sram 0x10000000 8388608 RTL_INSTANCE sram0)
# A sweep runs one linked image against every rung of a variant.
function(_doom_cpu_require_same_benchmark_map profile reference)
    get_property(instances GLOBAL PROPERTY "DOOM_CPU_SOC.${reference}.INSTANCES")
    set(fields INSTANCES REGIONS)
    foreach(instance IN LISTS instances)
        string(TOUPPER "${instance}" id)
        list(APPEND fields "WINDOW.${id}.BASE" "WINDOW.${id}.SIZE")
    endforeach()
    foreach(field IN LISTS fields)
        get_property(actual GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.${field}")
        get_property(expected GLOBAL PROPERTY "DOOM_CPU_SOC.${reference}.${field}")
        if(NOT actual STREQUAL expected)
            message(
                FATAL_ERROR
                "${profile} differs from ${reference} in ${field}: '${actual}' vs '${expected}'"
            )
        endif()
    endforeach()
endfunction()

function(_doom_cpu_add_index_board profile core)
    doom_cpu_add_soc_config(
        "${profile}"
        CORE "${core}"
        BSP headless
        ROM_REGION index_rom
        MEMORIES index_rom index_sram
        STACK_REGION index_sram
        ${ARGN}
    )
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_INDEX_BENCH_PROFILES "${profile}")
endfunction()

foreach(core IN ITEMS rd32i rd32im rd32imd)
    _doom_cpu_add_index_board("${core}-index-bench" "${core}")
endforeach()
set_property(GLOBAL PROPERTY DOOM_CPU_CLOCK_BENCH_PROFILES rd32imd-index-bench)
foreach(core IN ITEMS rd32imd-load-bypass-registered rd32imd-load-use-interlocked)
    _doom_cpu_add_index_board("${core}-index-bench" "${core}")
    _doom_cpu_require_same_benchmark_map("${core}-index-bench" rd32imd-index-bench)
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_CLOCK_BENCH_PROFILES "${core}-index-bench")
endforeach()
_doom_cpu_add_index_board(rd32imd-tp1-index-bench rd32imd PERIPHERALS tp1)
block()
    set(video_profiles "")
    foreach(core IN ITEMS rd32imd-multiplier-radix2 rd32imd rd32imd-pipelined-final-div19)
        set(profile "${core}-tp-index-bench")
        _doom_cpu_add_index_board("${profile}" "${core}" PERIPHERALS tp0)
        list(APPEND video_profiles "${profile}")
    endforeach()
    foreach(profile IN LISTS video_profiles)
        _doom_cpu_require_same_benchmark_map("${profile}" rd32imd-tp-index-bench)
    endforeach()
    set_property(GLOBAL PROPERTY DOOM_CPU_INDEX_VIDEO_PROFILES "${video_profiles}")
endblock()
get_property(ladders GLOBAL PROPERTY DOOM_CPU_CORE_LADDERS)
foreach(ladder IN LISTS ladders)
    get_property(rungs GLOBAL PROPERTY "DOOM_CPU_CORE_LADDERS.${ladder}.RUNGS")
    get_property(base GLOBAL PROPERTY "DOOM_CPU_CORE_LADDERS.${ladder}.BASE")
    foreach(rung IN LISTS rungs)
        _doom_cpu_add_index_board("${rung}-index-bench" "${rung}")
        if(base STREQUAL "rd32imd")
            _doom_cpu_add_index_board("${rung}-tp-index-bench" "${rung}" PERIPHERALS tp0)
            _doom_cpu_require_same_benchmark_map("${rung}-tp-index-bench" rd32imd-tp-index-bench)
        endif()
    endforeach()
endforeach()

# The comparison chips share the external ROM window and four data SRAM banks.
block()
    set(chip_profiles
        rd32i-rev1-chip
        rd32im-unoptimized-chip
        rd32imd-unoptimized-chip
        rd32imd-optimized-chip
    )
    set(chip_cores rd32i-history-0-base rd32im-history-0-base rd32imd-history-0-base rd32imd)
    foreach(profile core IN ZIP_LISTS chip_profiles chip_cores)
        doom_cpu_add_soc_config(
            ${profile}
            CORE ${core}
            BSP rd32i-base
            ROM_REGION index_rom
            MEMORIES index_rom sram0
            STACK_REGION sram0
            PERIPHERALS uart0
        )
    endforeach()
endblock()

# The packaged TP1 SoC uses the indexed ROM window and banked on-die SRAM.
doom_cpu_add_soc_config(
    rd32imd-tp1-chip
    CORE rd32imd
    BSP rd32i-base
    ROM_REGION index_rom
    MEMORIES index_rom doom_sram
    STACK_REGION doom_sram
    PERIPHERALS uart0 tp1
)
