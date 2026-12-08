find_package(Python3 REQUIRED COMPONENTS Interpreter)

if(BUILD_TESTING)
    add_custom_target(doom-test-inputs)
    add_test(NAME doom.index.receipt
        COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_doom_index_receipt.py")
    set_tests_properties(doom.index.receipt PROPERTIES LABELS doom)
endif()

function(doom_cpu_add_index_benchmark profile suffix watchdog_scale)
    cmake_parse_arguments(PARSE_ARGV 3 benchmark "" "BASELINE_INTERVALS_SHA256" "")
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
    set(runner "${profile}-sim")
    get_target_property(simulator ${runner} DOOM_CPU_RUNNER_EXECUTABLE)
    set(directory "${PROJECT_BINARY_DIR}/targets/${runner}")
    set(rom "${PROJECT_BINARY_DIR}/targets/${image}/${image}")
    set(command "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/check_doom_index.py"
        --sim "${simulator}" --rom "${rom}.bin" --elf "${rom}.elf"
        --objdump "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        --reference "$<TARGET_FILE:doomgeneric_index_reference>" --wad "${doomgeneric_wad}"
        --profile "${profile}" --memory-model one-cycle-rom-sram
        --cycle-limit-scale "${watchdog_scale}")
    get_property(core GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.CORE")
    get_property(instances GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.INSTANCES")
    if("tp0" IN_LIST instances)
        list(APPEND command --texel-metrics)
    endif()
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
        DOOM_CPU_BENCHMARK_PROFILE "${profile}"
        DOOM_CPU_BENCHMARK_FRAMES 40 DOOM_CPU_BENCHMARK_WATCHDOG "${watchdog_scale}"
        DOOM_CPU_BENCHMARK_TIER1 "${require_tier1}")

    if(BUILD_TESTING)
        add_dependencies(doom-test-inputs ${inputs})
        set(test "doom.index.gameplay${suffix}")
        math(EXPR timeout "240 * ${watchdog_scale}")
        add_test(NAME "${test}" COMMAND ${command} --frames 8 --output "${directory}/tests/gameplay")
        set_tests_properties("${test}" PROPERTIES LABELS doom TIMEOUT ${timeout})
        if("tp0" IN_LIST instances)
            set(acceptance_test "doom.index.acceptance${suffix}")
            add_test(NAME "${acceptance_test}" COMMAND ${command} --frames 40
                --output "${directory}/tests/acceptance")
            set_tests_properties("${acceptance_test}" PROPERTIES LABELS doom TIMEOUT ${timeout})
        endif()
        if(benchmark_BASELINE_INTERVALS_SHA256)
            set(parity_test "doom.index.receipt-parity${suffix}")
            set(frame_manifest_sha256 0a97e24628fbd788a55b3d3fce80babac210e468579ee2d4d9c9455de2fbf462)
            add_test(NAME "${parity_test}" COMMAND ${command} --frames 40 --warmup 1
                --output "${directory}/tests/receipt-parity"
                --expect-output-sha256 "${benchmark_BASELINE_INTERVALS_SHA256}" "${frame_manifest_sha256}")
            set_tests_properties("${parity_test}" PROPERTIES LABELS doom TIMEOUT ${timeout})
        endif()
        add_custom_target(check-doom-index${suffix}
            COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
                --no-tests=error -R "^doom[.]index[.]gameplay${suffix}$"
            DEPENDS ${inputs} USES_TERMINAL VERBATIM)
    endif()
endfunction()

# Pin frames 2–40 timing and all 40 frame hashes from d6c6eb3 with LLVM c11305f23.
doom_cpu_add_index_benchmark(rd32im-index-bench "" 1
    BASELINE_INTERVALS_SHA256 b5eeaff07a9d4c661423847d88ee2bc1616b82f2f87d8591e9838dbff9f31d60)
# Software multiply and divide add cycles without changing frame contents.
doom_cpu_add_index_benchmark(rd32i-index-bench "-rd32i" 4
    BASELINE_INTERVALS_SHA256 c200bf33feea12e4cc3930ea84f687008b1ef403932f3f1a5f4a73dd44c3cc94)
doom_cpu_add_index_benchmark(rd32imd-index-bench "-rd32imd" 1
    BASELINE_INTERVALS_SHA256 338b006d3ff7493a026f5c2383e00efdb1d9ea0bd529fd00515f6b1162ab9283)
doom_cpu_add_index_benchmark(rd32imd-tp-index-bench "-rd32imd-tp" 1)

if(BUILD_TESTING AND TARGET doomgeneric_index_reference)
    set_tests_properties(doom.index.acceptance-rd32imd-tp doom.index.receipt-parity-rd32imd
        PROPERTIES FIXTURES_SETUP doom_sweep_receipts)
    add_test(NAME doom.ladder.receipt-formats
        COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_sweep_receipts.py"
            "${PROJECT_BINARY_DIR}/targets/rd32imd-tp-index-bench-sim/tests/acceptance"
            "${PROJECT_BINARY_DIR}/targets/rd32imd-index-bench-sim/tests/receipt-parity")
    set_tests_properties(doom.ladder.receipt-formats PROPERTIES LABELS doom
        FIXTURES_REQUIRED doom_sweep_receipts)
endif()
