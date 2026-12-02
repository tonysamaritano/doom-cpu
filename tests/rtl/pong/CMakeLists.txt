find_package(Python3 REQUIRED COMPONENTS Interpreter)

add_executable(pong_test pong_test.cpp)
target_link_libraries(pong_test PRIVATE pong_model)
target_compile_features(pong_test PRIVATE cxx_std_17)

set(pong_coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${pong_coverage_dir}")

set(pong_coverage_inputs)
foreach(scenario IN ITEMS video controls rally scoring)
    set(coverage_file "${pong_coverage_dir}/${scenario}.dat")
    add_test(NAME pong.${scenario} COMMAND pong_test "${scenario}" "${coverage_file}")
    set_tests_properties(pong.${scenario} PROPERTIES
        FIXTURES_SETUP pong_coverage
        LABELS pong
        TIMEOUT 90
    )
    list(APPEND pong_coverage_inputs "${coverage_file}")
endforeach()

add_test(NAME pong.coverage
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/check_coverage.py"
        "${pong_coverage_dir}" "${DOOM_CPU_SOURCE_DIR}/rtl/examples/pong"
        ${pong_coverage_inputs}
)
set_tests_properties(pong.coverage PROPERTIES
    FIXTURES_REQUIRED pong_coverage
    LABELS pong
    TIMEOUT 15
)
