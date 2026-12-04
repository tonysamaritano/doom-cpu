find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(risc_doom_muldiv_test muldiv_test.cpp)
target_link_libraries(risc_doom_muldiv_test PRIVATE risc_doom_muldiv_model)

set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
foreach(suite IN ITEMS edges random protocol)
    set(data "${coverage_dir}/${suite}.dat")
    list(APPEND coverage_inputs "${data}")
    add_test(NAME risc_doom.muldiv.${suite} COMMAND risc_doom_muldiv_test "${suite}" "${data}")
    set_tests_properties(risc_doom.muldiv.${suite} PROPERTIES FIXTURES_SETUP muldiv_coverage)
endforeach()

add_test(NAME risc_doom.muldiv.coverage
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../../check_coverage.py"
        "${coverage_dir}" ${coverage_inputs} --rtl-sources ${design_SOURCES})
set_tests_properties(risc_doom.muldiv.coverage PROPERTIES FIXTURES_REQUIRED muldiv_coverage)
