# Keep default host and standalone RTL builds independent of the OS downloads.
option(DOOM_CPU_NUTTX_TESTS "Register the NuttX interpreter and cached RTL tests" OFF)
if(BUILD_TESTING AND DOOM_CPU_NUTTX_TESTS)
    # The suite audit and CTest must agree on what the hosted job selects.
    set(nuttx_labels nuttx nuttx-pins-ci)
    list(JOIN nuttx_labels "|" nuttx_selection)
    add_custom_target(nuttx-interpreter-inputs)
    add_custom_target(nuttx-ci-inputs DEPENDS nuttx-interpreter-inputs)
    add_custom_target(nuttx-test-inputs DEPENDS nuttx-ci-inputs)
    add_custom_target(
        check-nuttx-ci
        COMMAND
            "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
            --no-tests=error -L "^(${nuttx_selection})$"
        DEPENDS nuttx-ci-inputs
        USES_TERMINAL
        VERBATIM
    )
endif()

function(nuttx_register name suite seconds)
    if(NOT TARGET nuttx-test-inputs)
        return()
    endif()
    cmake_parse_arguments(PARSE_ARGV 3 run "" "WORKING_DIRECTORY" "COMMAND;PROPERTIES;CI_INPUTS")
    if(run_CI_INPUTS)
        add_dependencies(nuttx-ci-inputs ${run_CI_INPUTS})
        list(APPEND suite nuttx-pins-ci)
    elseif(suite STREQUAL "nuttx-rtl" OR suite STREQUAL "nuttx-long")
        list(APPEND suite local-only)
    endif()
    if(NOT run_WORKING_DIRECTORY)
        set(run_WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}")
    endif()
    add_test(NAME ${name} COMMAND ${run_COMMAND} WORKING_DIRECTORY "${run_WORKING_DIRECTORY}")
    set_tests_properties(
        ${name}
        PROPERTIES LABELS "${suite}" TIMEOUT ${seconds} ${run_PROPERTIES}
    )
endfunction()
