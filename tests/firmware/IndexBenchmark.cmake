find_package(Python3 REQUIRED COMPONENTS Interpreter)

if(BUILD_TESTING)
    add_custom_target(doom-test-inputs)
    add_test(NAME doom.index.receipt
        COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_doom_index_receipt.py")
    set_tests_properties(doom.index.receipt PROPERTIES LABELS doom)
endif()

function(doom_cpu_add_index_benchmark core suffix watchdog_scale)
    set(image "doom-index-uncompressed${suffix}")
    if(NOT TARGET doomgeneric_index_reference)
        # The image target explains how to initialize the missing source.
        add_custom_target(benchmark-doom-index${suffix} DEPENDS ${image})
        if(BUILD_TESTING)
            add_custom_target(check-doom-index${suffix} DEPENDS ${image})
            add_dependencies(doom-test-inputs ${image})
        endif()
        return()
    endif()
    set(runner "${core}-index-bench-sim")
    get_target_property(simulator ${runner} DOOM_CPU_RUNNER_EXECUTABLE)
    set(directory "${PROJECT_BINARY_DIR}/targets/${runner}")
    set(rom "${PROJECT_BINARY_DIR}/targets/${image}/${image}")
    set(command "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/check_doom_index.py"
        --sim "${simulator}" --rom "${rom}.bin" --elf "${rom}.elf"
        --objdump "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        --reference "$<TARGET_FILE:doomgeneric_index_reference>" --wad "${doomgeneric_wad}"
        --profile "${core}-index-bench" --memory-model one-cycle-rom-sram
        --cycle-limit-scale "${watchdog_scale}")
    set(require_tier1 FALSE)
    if(core STREQUAL "rd32imd")
        set(require_tier1 TRUE)
        list(APPEND command --require-tier1)
    endif()
    set(inputs ${image} ${runner} doomgeneric_index_reference doomgeneric-wad llvm-objdump)
    add_custom_target(benchmark-doom-index${suffix}
        COMMAND ${command} --frames 40 --output "${directory}/benchmark"
        DEPENDS ${inputs} USES_TERMINAL VERBATIM)
    set_target_properties(benchmark-doom-index${suffix} PROPERTIES
        DOOM_CPU_BENCHMARK_RECEIPT "${directory}/benchmark"
        DOOM_CPU_BENCHMARK_SIMULATOR "${simulator}"
        DOOM_CPU_BENCHMARK_PROFILE "${core}-index-bench"
        DOOM_CPU_BENCHMARK_FRAMES 40 DOOM_CPU_BENCHMARK_WATCHDOG "${watchdog_scale}"
        DOOM_CPU_BENCHMARK_TIER1 "${require_tier1}")

    if(BUILD_TESTING)
        add_dependencies(doom-test-inputs ${inputs})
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
doom_cpu_add_index_benchmark(rd32imd "-rd32imd" 1)
