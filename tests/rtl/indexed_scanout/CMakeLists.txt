include(../PeripheralTests.cmake)
add_peripheral_regression(
    indexed_scanout_test
    indexed_scanout_test.cpp
    indexed_scanout_model
    indexed_scanout.packets
)
target_include_directories(
    indexed_scanout_test
    PRIVATE "${CMAKE_CURRENT_LIST_DIR}/../../../src/doom-stream"
)
