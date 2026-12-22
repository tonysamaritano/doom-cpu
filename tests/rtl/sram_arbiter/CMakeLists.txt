find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(sram_arbiter_test arbiter_test.cpp)
target_link_libraries(sram_arbiter_test PRIVATE sram_arbiter_model)
set(coverage "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage}")
add_test(NAME sram_arbiter.regression COMMAND sram_arbiter_test "${coverage}/run.dat")
set_tests_properties(sram_arbiter.regression PROPERTIES FIXTURES_SETUP sram_arbiter_coverage)
add_test(
    NAME sram_arbiter.coverage
    COMMAND
        "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_LIST_DIR}/../check_coverage.py" "${coverage}"
        "${coverage}/run.dat" --rtl-sources ${design_SOURCES}
)
set_tests_properties(sram_arbiter.coverage PROPERTIES FIXTURES_REQUIRED sram_arbiter_coverage)
