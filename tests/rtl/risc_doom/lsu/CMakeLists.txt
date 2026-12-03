find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(risc_doom_lsu_test lsu_test.cpp)
target_link_libraries(risc_doom_lsu_test PRIVATE risc_doom_lsu_model)

set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
add_test(NAME risc_doom.lsu.protocol
    COMMAND risc_doom_lsu_test "${coverage_dir}/lsu.dat")
set_tests_properties(risc_doom.lsu.protocol PROPERTIES FIXTURES_SETUP lsu_coverage)
# Bus addresses identify words. The byte mask carries the lane selection.
add_test(NAME risc_doom.lsu.coverage
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../../check_coverage.py"
        "${coverage_dir}" "${coverage_dir}/lsu.dat" --rtl-sources ${design_SOURCES}
        --stable-bit "${design_SOURCES}" "req_addr[0]"
        --stable-bit "${design_SOURCES}" "req_addr[1]")
set_tests_properties(risc_doom.lsu.coverage PROPERTIES FIXTURES_REQUIRED lsu_coverage)
