find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(risc_doom_fetch_test fetch_test.cpp)
target_link_libraries(risc_doom_fetch_test PRIVATE risc_doom_fetch_model)

set(test_prefix risc_doom.fetch)
if(NOT DOOM_CPU_SIM_CONFIG STREQUAL default)
    string(APPEND test_prefix ".${DOOM_CPU_SIM_CONFIG}")
endif()
foreach(parameter IN ITEMS REDIRECT_OFFER PIPELINED)
    if("${parameter}=0" IN_LIST design_PARAMETERS)
        target_compile_definitions(risc_doom_fetch_test PRIVATE TEST_${parameter}=0)
    else()
        target_compile_definitions(risc_doom_fetch_test PRIVATE TEST_${parameter}=1)
    endif()
endforeach()
set(fetch_depth 2)
foreach(parameter IN LISTS design_PARAMETERS)
    if(parameter MATCHES "^DEPTH=([0-9]+)$")
        set(fetch_depth "${CMAKE_MATCH_1}")
    endif()
endforeach()
target_compile_definitions(risc_doom_fetch_test PRIVATE TEST_DEPTH=${fetch_depth})

set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
add_test(NAME ${test_prefix}.protocol COMMAND risc_doom_fetch_test "${coverage_dir}/fetch.dat")
set_tests_properties(${test_prefix}.protocol PROPERTIES FIXTURES_SETUP ${test_prefix}.data)
# Fetch PCs stay four-byte aligned across reset, sequential fetch and redirects.
foreach(
    pc
    IN
    ITEMS req_addr out_pc held_pc delivery_pc next_pc
)
    foreach(bit IN ITEMS 0 1)
        list(APPEND alignment_checks --stable-bit "${design_SOURCES}" "${pc}[${bit}]")
    endforeach()
endforeach()
if("PIPELINED=0" IN_LIST design_PARAMETERS)
    # The serial credit bound in fetch_properties.svh proves that these
    # counters fit in one bit.
    foreach(counter IN ITEMS pending stale buffered reserved)
        list(APPEND alignment_checks --stable-bit "${design_SOURCES}" "${counter}[1]")
    endforeach()
endif()
add_test(
    NAME ${test_prefix}.coverage
    COMMAND
        "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../../check_coverage.py"
        "${coverage_dir}" "${coverage_dir}/fetch.dat" --rtl-sources ${design_SOURCES}
        ${alignment_checks}
)
set_tests_properties(${test_prefix}.coverage PROPERTIES FIXTURES_REQUIRED ${test_prefix}.data)
