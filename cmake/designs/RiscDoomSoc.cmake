include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomCore.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/Uart.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/Spi.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/TxDma.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/SramArbiter.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/TexelPipeline.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../Soc.cmake")

doom_cpu_add_rtl_block(NAME risc_doom_soc SOURCES "../../rtl/soc/risc_doom_soc.v")
doom_cpu_add_design(NAME risc_doom_soc ROOT risc_doom_soc TOP risc_doom_soc HDL verilog-2005)

doom_cpu_add_rtl_block(NAME sram SOURCES "../../rtl/memory/sram.v" DEPENDS sram_arbiter)
doom_cpu_add_rtl_block(NAME external_rom)
doom_cpu_register_soc_rtl_instances(
    rom0=external_rom sram0=sram uart0=uart spi0=spi dma0=dma_controller tp0=texel_pipeline)

doom_cpu_add_mmio_instance(rom0 external_rom 0 16384)
doom_cpu_add_mmio_instance(sram0 sram 0x10000000 16384)
doom_cpu_add_mmio_instance(uart0 uart 0x40000000 8 PARAMETERS CLKS_PER_BIT=16)
set(base_peripherals uart0)
foreach(core IN ITEMS rd32i rd32im rd32imd rd32im-icache)
    doom_cpu_add_soc_config(${core}-base CORE ${core} BSP rd32i-base
        ROM_REGION rom0 MEMORIES rom0 sram0 STACK_REGION sram0 PERIPHERALS ${base_peripherals})
endforeach()

doom_cpu_add_mmio_instance(doom_rom external_rom 0 4194304 RTL_INSTANCE rom0)
doom_cpu_add_mmio_instance(doom_sram sram 0x10000000 524288 RTL_INSTANCE sram0)
doom_cpu_add_mmio_instance(spi0 spi 0x40000010 16 PARAMETERS HALF_PERIOD=2)
doom_cpu_add_mmio_instance(dma0 dma_controller 0x40000020 32)
doom_cpu_add_mmio_instance(tp0 texel_pipeline 0x40000040 32)
if(BUILD_TESTING)
    doom_cpu_add_soc_config(test-tp0 CORE rd32imd BSP rd32i-base
        ROM_REGION doom_rom MEMORIES doom_rom doom_sram STACK_REGION doom_sram PERIPHERALS ${base_peripherals} tp0)
endif()
doom_cpu_add_soc_config(rd32im-doom CORE rd32im BSP rd32i-base
    ROM_REGION doom_rom MEMORIES doom_rom doom_sram STACK_REGION doom_sram PERIPHERALS ${base_peripherals} spi0 dma0)
doom_cpu_add_mmio_instance(index_rom external_rom 0 8388608 RTL_INSTANCE rom0)
doom_cpu_add_mmio_instance(index_sram sram 0x10000000 8388608 RTL_INSTANCE sram0)
set(index_bench_cores rd32i rd32im rd32imd)
get_property(ladders GLOBAL PROPERTY DOOM_CPU_CORE_LADDERS)
foreach(ladder IN LISTS ladders)
    get_property(rungs GLOBAL PROPERTY "DOOM_CPU_CORE_LADDERS.${ladder}.RUNGS")
    list(APPEND index_bench_cores ${rungs})
endforeach()
foreach(core IN LISTS index_bench_cores)
    doom_cpu_add_soc_config(${core}-index-bench CORE ${core} BSP headless
        ROM_REGION index_rom MEMORIES index_rom index_sram STACK_REGION index_sram)
endforeach()
doom_cpu_add_soc_config(rd32imd-tp-index-bench CORE rd32imd BSP headless
    ROM_REGION index_rom MEMORIES index_rom index_sram STACK_REGION index_sram PERIPHERALS tp0)
