include(../PeripheralTests.cmake)
add_peripheral_regression(
    input_levels_test
    input_levels_test.cpp
    input_levels_model
    input_levels.samples
)
