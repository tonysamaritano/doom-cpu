find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(risc_doom_alu_test alu_test.cpp)
target_link_libraries(risc_doom_alu_test PRIVATE risc_doom_alu_model)

set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
foreach(suite IN ITEMS edges bits random)
    set(data "${coverage_dir}/${suite}.dat")
    list(APPEND coverage_inputs "${data}")
    add_test(NAME risc_doom.alu.${suite} COMMAND risc_doom_alu_test "${suite}" "${data}")
    set_tests_properties(risc_doom.alu.${suite} PROPERTIES FIXTURES_SETUP alu_coverage)
endforeach()

add_test(
    NAME risc_doom.alu.coverage
    COMMAND
        "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../../check_coverage.py"
        "${coverage_dir}" ${coverage_inputs} --rtl-sources ${design_SOURCES} --require-kinds line
        toggle
)
set_tests_properties(risc_doom.alu.coverage PROPERTIES FIXTURES_REQUIRED alu_coverage)
