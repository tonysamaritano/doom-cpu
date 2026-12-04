set(profile "DOOM_CPU_SOC.${DOOM_CPU_SIM_CONFIG}")
get_property(rom_base GLOBAL PROPERTY "${profile}.ROM_BASE")
get_property(rom_size GLOBAL PROPERTY "${profile}.ROM_SIZE")
get_property(uart_clks_per_bit GLOBAL PROPERTY "${profile}.UART0_CLKS_PER_BIT")
if(NOT rom_size OR NOT uart_clks_per_bit MATCHES "^[1-9][0-9]*$" OR uart_clks_per_bit LESS 4)
    message(FATAL_ERROR "The RD32I simulator requires a ROM and UART0 with at least four clocks per bit")
endif()

get_property(sram_base GLOBAL PROPERTY "${profile}.WINDOW.SRAM0.BASE")
get_property(sram_size GLOBAL PROPERTY "${profile}.WINDOW.SRAM0.SIZE")
if(NOT sram_size)
    message(FATAL_ERROR "The RD32I simulator requires an SRAM0 memory region")
endif()

add_executable(rd32i_sim main.cpp framebuffer.cpp)
target_compile_definitions(rd32i_sim PRIVATE
    "RD32I_ROM_BASE=${rom_base}" "RD32I_ROM_SIZE=${rom_size}" "RD32I_UART_CLKS_PER_BIT=${uart_clks_per_bit}"
    "RD32I_SRAM_BASE=${sram_base}" "RD32I_SRAM_SIZE=${sram_size}")
target_link_libraries(rd32i_sim PRIVATE ${model_target})

if(APPLE)
    enable_language(OBJCXX)
    find_library(RD32I_APPKIT_FRAMEWORK AppKit REQUIRED)
    target_sources(rd32i_sim PRIVATE framebuffer_window.mm)
    target_compile_definitions(rd32i_sim PRIVATE RD32I_FRAMEBUFFER_WINDOW)
    set_target_properties(rd32i_sim PROPERTIES OBJCXX_STANDARD 17 OBJCXX_STANDARD_REQUIRED YES)
    target_compile_options(rd32i_sim PRIVATE $<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>)
    target_link_libraries(rd32i_sim PRIVATE "${RD32I_APPKIT_FRAMEWORK}")
endif()
