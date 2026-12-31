find_package(Python3 REQUIRED COMPONENTS Interpreter)

if(BUILD_TESTING)
    add_custom_target(doom-test-inputs)
    if(TARGET doomgeneric_index_reference)
        block()
            get_property(
                targets
                DIRECTORY "${PROJECT_SOURCE_DIR}/firmware/examples/doomgeneric"
                PROPERTY BUILDSYSTEM_TARGETS
            )
            set(roms "")
            foreach(target IN LISTS targets)
                get_target_property(rom "${target}" DOOM_CPU_FIRMWARE_ROM)
                if(rom)
                    list(APPEND roms "${rom}")
                    add_dependencies(doom-test-inputs "${target}")
                endif()
            endforeach()
            add_test(
                NAME doom.rom.paths
                COMMAND
                    "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_rom_paths.py"
                    "${PROJECT_SOURCE_DIR}" "${PROJECT_BINARY_DIR}" ${roms}
            )
            set_tests_properties(doom.rom.paths PROPERTIES LABELS "doom;guest-ci")
        endblock()
    endif()
    add_test(
        NAME doom.index.receipt
        COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_doom_index_receipt.py"
    )
    set_tests_properties(doom.index.receipt PROPERTIES LABELS "host;doom")
endif()

function(doom_cpu_index_benchmark_flags profile output)
    get_property(core GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.CORE")
    get_property(instances GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.INSTANCES")
    get_property(extensions GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${core}.EXTENSIONS")
    set(flags "")
    if("tp1" IN_LIST instances)
        list(APPEND flags --texel-metrics tp1)
    elseif("tp0" IN_LIST instances)
        list(APPEND flags --texel-metrics)
    endif()
    if("dfix" IN_LIST extensions AND "dspot" IN_LIST extensions AND "dlbux" IN_LIST extensions)
        list(APPEND flags --require-tier1)
    endif()
    set(${output} "${flags}" PARENT_SCOPE)
endfunction()

function(doom_cpu_add_index_benchmark profile suffix watchdog_scale)
    cmake_parse_arguments(
        PARSE_ARGV 3
        benchmark
        "BENCHMARK_ONLY"
        "BASELINE_INTERVALS_SHA256;IMAGE"
        ""
    )
    set(image "${benchmark_IMAGE}")
    if(NOT image)
        set(image "doom-index-uncompressed${suffix}")
    endif()
    if(NOT TARGET doomgeneric_index_reference)
        # The image target explains how to initialize the missing source.
        add_custom_target(benchmark-doom-index${suffix} DEPENDS ${image})
        if(BUILD_TESTING AND NOT benchmark_BENCHMARK_ONLY)
            add_custom_target(check-doom-index${suffix} DEPENDS ${image})
            add_dependencies(doom-test-inputs ${image})
        endif()
        return()
    endif()
    set(runner "${profile}-sim")
    get_target_property(simulator ${runner} DOOM_CPU_RUNNER_EXECUTABLE)
    set(directory "${PROJECT_BINARY_DIR}/targets/${runner}")
    set(rom "${PROJECT_BINARY_DIR}/targets/${image}/${image}")
    set(command
        "${Python3_EXECUTABLE}"
        -B
        "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/check_doom_index.py"
        --sim
        "${simulator}"
        --rom
        "${rom}.bin"
        --elf
        "${rom}.elf"
        --objdump
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        --reference
        "$<TARGET_FILE:doomgeneric_index_reference>"
        --wad
        "${doomgeneric_wad}"
        --profile
        "${profile}"
        --memory-model
        one-cycle-rom-sram
        --cycle-limit-scale
        "${watchdog_scale}"
    )
    doom_cpu_index_benchmark_flags("${profile}" flags)
    list(APPEND command ${flags})
    set(inputs
        ${image}
        ${runner}
        doomgeneric_index_reference
        doomgeneric-wad
        llvm-objdump
    )
    add_custom_target(
        benchmark-doom-index${suffix}
        COMMAND ${command} --frames 40 --output "${directory}/benchmark"
        DEPENDS ${inputs}
        USES_TERMINAL
        VERBATIM
    )
    set_target_properties(
        benchmark-doom-index${suffix}
        PROPERTIES
            DOOM_CPU_BENCHMARK_RECEIPT "${directory}/benchmark"
            DOOM_CPU_BENCHMARK_SIMULATOR "${simulator}"
            DOOM_CPU_BENCHMARK_PROFILE "${profile}"
            DOOM_CPU_BENCHMARK_FRAMES 40
            DOOM_CPU_BENCHMARK_WATCHDOG "${watchdog_scale}"
    )

    if(BUILD_TESTING AND NOT benchmark_BENCHMARK_ONLY)
        add_dependencies(doom-test-inputs ${inputs})
        set(test "doom.index.gameplay${suffix}")
        math(EXPR timeout "240 * ${watchdog_scale}")
        add_test(
            NAME "${test}"
            COMMAND ${command} --frames 8 --output "${directory}/tests/gameplay"
        )
        set_tests_properties(
            "${test}"
            PROPERTIES LABELS "doom;guest-ci;index${suffix}" TIMEOUT ${timeout}
        )
        if(profile STREQUAL "rd32imd-tp-index-bench")
            add_test(
                NAME doom.index.memory-display-rd32imd-tp
                COMMAND
                    "${Python3_EXECUTABLE}" -B
                    "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/check_doom_index_display.py"
                    "${PROJECT_SOURCE_DIR}/sim/doom-index-bench/launch.py" "${simulator}"
                    "${rom}.bin" "${rom}.elf" "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
                    "${doomgeneric_wad}" "${directory}/tests"
            )
            set_tests_properties(
                doom.index.memory-display-rd32imd-tp
                PROPERTIES LABELS "doom;guest-ci" TIMEOUT 300
            )
        endif()
        set(live_image "doom-index-live${suffix}")
        if(TARGET ${live_image})
            get_property(instances GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.INSTANCES")
            if("tp1" IN_LIST instances)
                set(engine TP1)
            else()
                set(engine TP0)
            endif()
            get_target_property(live_rom ${live_image} DOOM_CPU_FIRMWARE_ROM)
            get_target_property(live_elf ${live_image} DOOM_CPU_FIRMWARE_ELF)
            add_dependencies(doom-test-inputs ${live_image})
            add_test(
                NAME doom.index.live${suffix}
                COMMAND
                    "${Python3_EXECUTABLE}" -B
                    "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/check_doom_index_live.py" "${simulator}"
                    "${live_rom}" "${live_elf}" "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
                    "${directory}/tests" --engine "${engine}"
            )
            set_tests_properties(
                doom.index.live${suffix}
                PROPERTIES LABELS "doom;guest-ci" TIMEOUT 300
            )
        endif()
        if(benchmark_BASELINE_INTERVALS_SHA256)
            set(parity_test "doom.index.receipt-parity${suffix}")
            set(frame_manifest_sha256
                0a97e24628fbd788a55b3d3fce80babac210e468579ee2d4d9c9455de2fbf462
            )
            add_test(
                NAME "${parity_test}"
                COMMAND
                    ${command} --frames 40 --warmup 1 --output "${directory}/tests/receipt-parity"
                    --expect-output-sha256 "${benchmark_BASELINE_INTERVALS_SHA256}"
                    "${frame_manifest_sha256}"
            )
            set_tests_properties(
                "${parity_test}"
                PROPERTIES LABELS "doom;guest-ci;index${suffix}" TIMEOUT ${timeout}
            )
        endif()
        add_custom_target(
            check-doom-index${suffix}
            COMMAND
                "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
                --no-tests=error -L "^index${suffix}$"
            DEPENDS ${inputs}
            USES_TERMINAL
            VERBATIM
        )
    endif()
endfunction()

# Pin frames 2–40 timing and all 40 frame hashes from d6c6eb3 with LLVM c11305f23.
doom_cpu_add_index_benchmark(
    rd32im-index-bench
    ""
    1
    BASELINE_INTERVALS_SHA256 b5eeaff07a9d4c661423847d88ee2bc1616b82f2f87d8591e9838dbff9f31d60
)
# Software multiply and divide add cycles without changing frame contents.
doom_cpu_add_index_benchmark(
    rd32i-index-bench
    "-rd32i"
    4
    BASELINE_INTERVALS_SHA256 c200bf33feea12e4cc3930ea84f687008b1ef403932f3f1a5f4a73dd44c3cc94
)
doom_cpu_add_index_benchmark(
    rd32imd-index-bench
    "-rd32imd"
    1
    BASELINE_INTERVALS_SHA256 338b006d3ff7493a026f5c2383e00efdb1d9ea0bd529fd00515f6b1162ab9283
)
doom_cpu_add_index_benchmark(
    rd32imd-tp1-index-bench
    "-rd32imd-tp1"
    1
    BASELINE_INTERVALS_SHA256 2c7a3bd49592fcfefdaa61b43ee8b13a23c669bfdb4c10367f9d2c33efbb469f
)
doom_cpu_add_index_benchmark(
    rd32imd-tp-index-bench
    "-rd32imd-tp"
    1
    BASELINE_INTERVALS_SHA256 fc43fb25d77f09f51eff84135bdd5ab42753a0c342a371b72f18084b680a8370
)

# Timing-only variants run the exact same linked image as the stock core.
block()
    set(image doom-index-uncompressed-rd32imd)
    get_property(profiles GLOBAL PROPERTY DOOM_CPU_CLOCK_BENCH_PROFILES)
    set(benchmarks "")
    set(variants "")
    foreach(profile IN LISTS profiles)
        get_property(core GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.CORE")
        set(benchmark "benchmark-doom-index-${core}")
        if(NOT profile STREQUAL "rd32imd-index-bench")
            doom_cpu_add_index_benchmark("${profile}" "-${core}" 1 IMAGE "${image}" BENCHMARK_ONLY)
        endif()
        list(APPEND benchmarks "${benchmark}")
        if(TARGET doomgeneric_index_reference)
            get_target_property(receipt "${benchmark}" DOOM_CPU_BENCHMARK_RECEIPT)
            list(APPEND variants --variant "${profile}" "${receipt}")
        endif()
    endforeach()
    if(TARGET doomgeneric_index_reference)
        add_custom_target(
            rd32imd-clock-compare
            COMMAND
                "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/clock_compare.py" --output
                "${PROJECT_BINARY_DIR}/targets/rd32imd-clock-compare" ${variants}
            DEPENDS ${benchmarks}
            USES_TERMINAL
            VERBATIM
        )
    else()
        add_custom_target(rd32imd-clock-compare DEPENDS ${image})
    endif()
endblock()

if(BUILD_TESTING)
    foreach(
        test
        IN
        ITEMS
            doom-tp1-zone-test
            doom-status-number-test
            doom-command-test
            doom-level-test
            tbt-preview
            tbt-deferred-inputs
            tbt-ownership-test
            tbt-images-test
            tbt-home-test
            tbt-power-test
    )
        if(TARGET ${test})
            add_dependencies(doom-test-inputs ${test})
        endif()
    endforeach()
    block()
        set(image doom-index-uncompressed-rd32imd-tp)
        if(TARGET doomgeneric_index_reference)
            set(inputs ${image} doomgeneric_index_reference doomgeneric-wad llvm-objdump)
            set(output "${PROJECT_BINARY_DIR}/targets/doom-index-video/replay")
            set(variants "")
            get_property(profiles GLOBAL PROPERTY DOOM_CPU_INDEX_VIDEO_PROFILES)
            foreach(profile IN LISTS profiles)
                set(runner "${profile}-sim")
                get_target_property(simulator ${runner} DOOM_CPU_RUNNER_EXECUTABLE)
                list(APPEND inputs ${runner})
                list(APPEND variants --variant "${profile}" "${simulator}")
            endforeach()

            add_test(
                NAME doom.index.video
                COMMAND
                    "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_doom_index_video.py"
                    --rom "$<TARGET_PROPERTY:${image},DOOM_CPU_FIRMWARE_ROM>" --elf
                    "$<TARGET_PROPERTY:${image},DOOM_CPU_FIRMWARE_ELF>" --objdump
                    "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump" --reference
                    "$<TARGET_FILE:doomgeneric_index_reference>" --wad "${doomgeneric_wad}" --output
                    "${output}" ${variants}
            )
            set_tests_properties(doom.index.video PROPERTIES LABELS "doom;guest-ci" TIMEOUT 720)
            add_custom_target(
                check-doom-index-video
                COMMAND
                    "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
                    --no-tests=error -R "^doom[.]index[.]video$"
                COMMAND "${CMAKE_COMMAND}" -E cat "${output}/table.md"
                DEPENDS ${inputs}
                USES_TERMINAL
                VERBATIM
            )
            add_dependencies(doom-test-inputs ${inputs})
        else()
            add_custom_target(check-doom-index-video DEPENDS ${image})
        endif()
    endblock()
endif()

if(BUILD_TESTING AND TARGET doomgeneric_index_reference)
    set_tests_properties(
        doom.index.receipt-parity-rd32imd-tp
        doom.index.receipt-parity-rd32imd
        PROPERTIES FIXTURES_SETUP doom_sweep_receipts
    )
    add_test(
        NAME doom.ladder.receipt-formats
        COMMAND
            "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_sweep_receipts.py"
            "${PROJECT_BINARY_DIR}/targets/rd32imd-tp-index-bench-sim/tests/receipt-parity"
            "${PROJECT_BINARY_DIR}/targets/rd32imd-index-bench-sim/tests/receipt-parity"
    )
    set_tests_properties(
        doom.ladder.receipt-formats
        PROPERTIES LABELS "doom;guest-ci" FIXTURES_REQUIRED doom_sweep_receipts
    )
endif()
