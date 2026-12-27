add_executable(uart_test uart_test.cpp)
target_include_directories(uart_test PRIVATE ${design_INCLUDE_DIRS})
target_link_libraries(uart_test PRIVATE uart_model)
set(suite uart)
foreach(parameter IN LISTS design_PARAMETERS)
    if(parameter MATCHES "^[RT]X_(DEPTH|TRIGGER)=")
        target_compile_definitions(uart_test PRIVATE "TEST_${parameter}")
        set(suite "uart.${DOOM_CPU_SIM_CONFIG}")
    endif()
endforeach()
find_package(Python3 REQUIRED COMPONENTS Interpreter)
set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
add_test(NAME ${suite}.serial COMMAND uart_test "${coverage_dir}/serial.dat")
set_tests_properties(${suite}.serial PROPERTIES FIXTURES_SETUP ${suite}_coverage)
add_test(
    NAME ${suite}.coverage
    COMMAND
        "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../check_coverage.py" "${coverage_dir}"
        "${coverage_dir}/serial.dat" --rtl-sources ${design_SOURCES} --report-only-toggle
)
set_tests_properties(${suite}.coverage PROPERTIES FIXTURES_REQUIRED ${suite}_coverage)
