include(../PeripheralTests.cmake)
add_peripheral_regression(
    indexed_scanout_test
    indexed_scanout_test.cpp
    indexed_scanout_model
    indexed_scanout.packets
)
