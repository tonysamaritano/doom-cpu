include(../PeripheralTests.cmake)
add_peripheral_regression(arbiter_test arbiter_test.cpp tx_mmio_arbiter_model dma.arbitration)
