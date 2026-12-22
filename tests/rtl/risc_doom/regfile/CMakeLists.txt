find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(risc_doom_regfile_test regfile_test.cpp)
target_link_libraries(risc_doom_regfile_test PRIVATE risc_doom_regfile_model)

set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
add_test(NAME risc_doom.regfile.ports COMMAND risc_doom_regfile_test "${coverage_dir}/ports.dat")
set_tests_properties(risc_doom.regfile.ports PROPERTIES FIXTURES_SETUP regfile_coverage)
add_test(
    NAME risc_doom.regfile.coverage
    COMMAND
        "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../../check_coverage.py"
        "${coverage_dir}" "${coverage_dir}/ports.dat" --rtl-sources ${design_SOURCES}
)
set_tests_properties(risc_doom.regfile.coverage PROPERTIES FIXTURES_REQUIRED regfile_coverage)
