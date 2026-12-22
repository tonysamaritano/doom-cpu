find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(risc_doom_muldiv_test muldiv_test.cpp)
target_link_libraries(risc_doom_muldiv_test PRIVATE risc_doom_muldiv_model)
target_compile_definitions(
    risc_doom_muldiv_test
    PRIVATE
        TEST_DFIX=$<IN_LIST:ENABLE_DFIX=1,${design_PARAMETERS}>
        TEST_BOOTH4=$<NOT:$<IN_LIST:MULTIPLIER=0,${design_PARAMETERS}>>
        TEST_PIPELINED=$<IN_LIST:DIVIDER=1,${design_PARAMETERS}>
)

set(test_prefix risc_doom.muldiv)
if(NOT DOOM_CPU_SIM_CONFIG STREQUAL default)
    string(APPEND test_prefix ".${DOOM_CPU_SIM_CONFIG}")
endif()
if(DIVIDER=1 IN_LIST design_PARAMETERS)
    set(coverage_checker "${CMAKE_CURRENT_SOURCE_DIR}/pipelined_coverage.py")
else()
    set(coverage_checker "${CMAKE_CURRENT_SOURCE_DIR}/../../check_coverage.py")
    list(APPEND coverage_options --stable-bit "${design_SOURCES}" divide_result_valid)
    foreach(port IN ITEMS divide_result multiply_result)
        foreach(bit RANGE 0 31)
            list(APPEND coverage_options --stable-bit "${design_SOURCES}" "${port}[${bit}]")
        endforeach()
    endforeach()
    if(ENABLE_DFIX=1 IN_LIST design_PARAMETERS)
        set(first_constant_high_bit 16)
    else()
        set(first_constant_high_bit 0)
    endif()
    # The divider seeds the high half with zero or 16 shifted bits and
    # the low half with 32 bits. Request lengths are 0, 18 and 33.
    foreach(bit RANGE ${first_constant_high_bit} 34)
        list(
            APPEND coverage_options
            --stable-bit
            "${design_SOURCES}"
            "iterative.division_high[${bit}]"
        )
    endforeach()
    foreach(bit IN ITEMS 32 33)
        list(
            APPEND coverage_options
            --stable-bit
            "${design_SOURCES}"
            "iterative.division_low[${bit}]"
        )
    endforeach()
    set(request_constant_bits 2 3)
    set(iteration_constant_bits 2 3)
    if(MULTIPLIER=0 IN_LIST design_PARAMETERS)
        # radix2_iteration_count and radix2_request_count in Proof.cmake
        # establish these constant bits for both radix-2 configurations.
        set(iteration_constant_bits
            0
            1
            2
            3
            4
            5
        )
        list(APPEND request_constant_bits 1 4)
        if(NOT ENABLE_DFIX=1 IN_LIST design_PARAMETERS)
            list(APPEND request_constant_bits 0 5)
        endif()
    endif()
    foreach(bit IN LISTS request_constant_bits)
        list(
            APPEND coverage_options
            --stable-bit
            "${design_SOURCES}"
            "iterative.request_cycles[${bit}]"
        )
    endforeach()
    foreach(bit IN LISTS iteration_constant_bits)
        list(
            APPEND coverage_options
            --stable-bit
            "${design_SOURCES}"
            "iterative.iteration_cycles[${bit}]"
        )
    endforeach()
endif()
set(coverage_fixture "${test_prefix}.data")

set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
foreach(suite IN ITEMS edges random protocol)
    set(data "${coverage_dir}/${suite}.dat")
    list(APPEND coverage_inputs "${data}")
    add_test(NAME ${test_prefix}.${suite} COMMAND risc_doom_muldiv_test "${suite}" "${data}")
    set_tests_properties(${test_prefix}.${suite} PROPERTIES FIXTURES_SETUP "${coverage_fixture}")
endforeach()

add_test(
    NAME ${test_prefix}.coverage
    COMMAND
        "${Python3_EXECUTABLE}" -B "${coverage_checker}" "${coverage_dir}" ${coverage_inputs}
        --rtl-sources ${design_SOURCES} ${coverage_options}
)
set_tests_properties(${test_prefix}.coverage PROPERTIES FIXTURES_REQUIRED "${coverage_fixture}")
