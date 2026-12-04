include(../PeripheralTests.cmake)
add_peripheral_regression(tx_dma_test tx_dma_test.cpp tx_dma_model dma.transfers)
