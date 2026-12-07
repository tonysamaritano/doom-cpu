set(doom_index_test_inputs llvm-objdump)

function(doom_cpu_add_index_benchmark core suffix watchdog_scale)
    set(image "doom-index-bench${suffix}")
    set(runner "${core}-index-bench-sim")
    set(directory "${PROJECT_BINARY_DIR}/targets/${runner}")
    set(rom "${PROJECT_BINARY_DIR}/targets/${image}/${image}")
    set(command "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/check_doom_index.py"
        --sim "${directory}/app/doom_index_bench" --rom "${rom}.bin" --elf "${rom}.elf"
        --objdump "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        --cycle-limit-scale "${watchdog_scale}")
    set(inputs ${image} ${runner} llvm-objdump)
    set(doom_index_test_inputs ${doom_index_test_inputs} ${image} ${runner} PARENT_SCOPE)
    add_custom_target(benchmark-doom-index${suffix}
        COMMAND ${command} --frames 40 --output "${directory}/benchmark"
        DEPENDS ${inputs} USES_TERMINAL VERBATIM)

    if(BUILD_TESTING)
        set(test "doom.index.gameplay${suffix}")
        math(EXPR timeout "240 * ${watchdog_scale}")
        add_test(NAME "${test}" COMMAND ${command} --frames 8 --output "${directory}/tests/gameplay")
        set_tests_properties("${test}" PROPERTIES LABELS doom TIMEOUT ${timeout})
        add_custom_target(check-doom-index${suffix}
            COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
                --no-tests=error -R "^doom[.]index[.]gameplay${suffix}$"
            DEPENDS ${inputs} USES_TERMINAL VERBATIM)
    endif()
endfunction()

doom_cpu_add_index_benchmark(rd32im "" 1)
# Software multiply and divide add cycles without changing frame contents.
doom_cpu_add_index_benchmark(rd32i "-rd32i" 4)
