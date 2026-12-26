add_executable(sram_bank_test bank_test.cpp)
target_link_libraries(sram_bank_test PRIVATE nangate_sram_model)
target_compile_definitions(sram_bank_test PRIVATE TEST_${design_PARAMETERS})
add_test(NAME nangate_sram.${DOOM_CPU_SIM_CONFIG} COMMAND sram_bank_test)
