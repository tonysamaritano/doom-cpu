# Keep default host and standalone RTL builds independent of the OS downloads.
option(DOOM_CPU_NUTTX_TESTS "Register the NuttX interpreter and cached RTL tests" OFF)
if(BUILD_TESTING AND DOOM_CPU_NUTTX_TESTS)
    set(nuttx_labels nuttx nuttx-rtl nuttx-long)
    add_custom_target(nuttx-interpreter-inputs)
    add_custom_target(nuttx-test-inputs DEPENDS nuttx-interpreter-inputs)
    add_custom_target(
        check-nuttx-ci
        COMMAND
            "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
            --no-tests=error -L "^nuttx$"
        DEPENDS nuttx-interpreter-inputs
        USES_TERMINAL
        VERBATIM
    )
endif()

function(nuttx_register name suite seconds)
    if(NOT TARGET nuttx-test-inputs)
        return()
    endif()
    cmake_parse_arguments(PARSE_ARGV 3 run "" "WORKING_DIRECTORY" "COMMAND;PROPERTIES")
    if(NOT run_WORKING_DIRECTORY)
        set(run_WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}")
    endif()
    add_test(NAME ${name} COMMAND ${run_COMMAND} WORKING_DIRECTORY "${run_WORKING_DIRECTORY}")
    set_tests_properties(
        ${name}
        PROPERTIES LABELS "${suite}" TIMEOUT ${seconds} ${run_PROPERTIES}
    )
endfunction()
