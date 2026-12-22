find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(risc_doom_decode_test decode_test.cpp)
target_link_libraries(risc_doom_decode_test PRIVATE risc_doom_decode_model)
set(test_name "risc_doom.decode.${DOOM_CPU_SIM_CONFIG}")
set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
add_test(
    NAME "${test_name}"
    COMMAND risc_doom_decode_test "${DOOM_CPU_SIM_CONFIG}" "${coverage_dir}/decode.dat"
)
set_tests_properties("${test_name}" PROPERTIES FIXTURES_SETUP "${test_name}.data")
add_test(
    NAME "${test_name}.coverage"
    COMMAND
        "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../../check_coverage.py"
        "${coverage_dir}" "${coverage_dir}/decode.dat" --rtl-sources ${design_SOURCES}
)
set_tests_properties("${test_name}.coverage" PROPERTIES FIXTURES_REQUIRED "${test_name}.data")
