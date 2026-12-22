function(add_peripheral_regression target source model test)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    add_executable(${target} "${source}")
    target_link_libraries(${target} PRIVATE ${model})
    set(directory "${CMAKE_CURRENT_BINARY_DIR}/coverage")
    file(MAKE_DIRECTORY "${directory}")
    add_test(NAME ${test} COMMAND ${target} "${directory}/run.dat")
    set_tests_properties(${test} PROPERTIES FIXTURES_SETUP ${target}_coverage)
    add_test(
        NAME ${test}.coverage
        COMMAND
            "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/check_coverage.py"
            "${directory}" "${directory}/run.dat" --rtl-sources ${design_SOURCES}
            --report-only-toggle
    )
    set_tests_properties(${test}.coverage PROPERTIES FIXTURES_REQUIRED ${target}_coverage)
endfunction()
