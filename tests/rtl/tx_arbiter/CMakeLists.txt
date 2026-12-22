include(../PeripheralTests.cmake)
set(test_name dma.arbitration)
set(test_target arbiter_test)
if(DOOM_CPU_SIM_CONFIG STREQUAL "next-cycle")
    set(test_name dma.arbitration.next_cycle)
    set(test_target arbiter_next_cycle_test)
endif()
add_peripheral_regression(${test_target} arbiter_test.cpp tx_mmio_arbiter_model ${test_name})
target_compile_definitions(
    ${test_target}
    PRIVATE FIXED_RESPONSE=$<STREQUAL:${DOOM_CPU_SIM_CONFIG},next-cycle>
)
