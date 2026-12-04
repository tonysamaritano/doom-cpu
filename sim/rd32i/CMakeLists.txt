set(profile "DOOM_CPU_SOC.${DOOM_CPU_SIM_CONFIG}")
get_property(rom_base GLOBAL PROPERTY "${profile}.ROM_BASE")
get_property(rom_size GLOBAL PROPERTY "${profile}.ROM_SIZE")
get_property(uart_clks_per_bit GLOBAL PROPERTY "${profile}.UART0_CLKS_PER_BIT")
if(NOT rom_size OR NOT uart_clks_per_bit MATCHES "^[1-9][0-9]*$" OR uart_clks_per_bit LESS 4)
    message(FATAL_ERROR "The RD32I simulator requires a ROM and UART0 with at least four clocks per bit")
endif()

add_executable(rd32i_sim main.cpp)
target_compile_definitions(rd32i_sim PRIVATE
    "RD32I_ROM_BASE=${rom_base}" "RD32I_ROM_SIZE=${rom_size}" "RD32I_UART_CLKS_PER_BIT=${uart_clks_per_bit}")
target_link_libraries(rd32i_sim PRIVATE ${model_target})
