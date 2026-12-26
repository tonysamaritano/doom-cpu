include(../PeripheralTests.cmake)
add_peripheral_regression(irq_timer_test irq_timer_test.cpp irq_timer_model irq_timer.interrupts)
target_include_directories(irq_timer_test PRIVATE ${design_INCLUDE_DIRS})
