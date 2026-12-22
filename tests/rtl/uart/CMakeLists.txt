add_executable(uart_test uart_test.cpp)
target_link_libraries(uart_test PRIVATE uart_model)
find_package(Python3 REQUIRED COMPONENTS Interpreter)
set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
add_test(NAME uart.serial COMMAND uart_test "${coverage_dir}/serial.dat")
set_tests_properties(uart.serial PROPERTIES FIXTURES_SETUP uart_coverage)
add_test(
    NAME uart.coverage
    COMMAND
        "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../check_coverage.py" "${coverage_dir}"
        "${coverage_dir}/serial.dat" --rtl-sources ${design_SOURCES} --report-only-toggle
)
set_tests_properties(uart.coverage PROPERTIES FIXTURES_REQUIRED uart_coverage)
