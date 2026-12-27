include(../PeripheralTests.cmake)
add_peripheral_regression(
    flash_reader_test
    flash_reader_test.cpp
    flash_reader_model
    flash_reader.read
)
