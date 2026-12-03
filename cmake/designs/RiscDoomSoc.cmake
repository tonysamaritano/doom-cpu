include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomCore.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/Uart.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../Soc.cmake")

doom_cpu_add_soc_core(rd32i BLOCKS risc_doom_core)
doom_cpu_add_rtl_block(NAME risc_doom_soc SOURCES "../../rtl/soc/risc_doom_soc.v")
doom_cpu_add_design(NAME risc_doom_soc ROOT risc_doom_soc TOP risc_doom_soc HDL verilog-2005)

doom_cpu_add_rtl_block(NAME sram SOURCES "../../rtl/memory/sram.v")
doom_cpu_add_mmio_instance(sram0 sram 0x10000000 16384)
doom_cpu_add_mmio_instance(uart0 uart 0x40000000 8)
set(base_peripherals uart0)
doom_cpu_add_soc_config(rd32i-base CORE rd32i MEMORIES sram0 STACK_REGION sram0 PERIPHERALS ${base_peripherals})
