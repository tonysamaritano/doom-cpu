include(../PeripheralTests.cmake)
add_peripheral_regression(
    tft_scanout_test
    tft_scanout_test.cpp
    tft_scanout_model
    tft_scanout.display
)
