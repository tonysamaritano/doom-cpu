include_guard(GLOBAL)

add_custom_target(firmware-test-inputs)
add_custom_target(check-firmware
    COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}"
        --label-regex "^firmware$" --no-tests=error --output-on-failure
    USES_TERMINAL
    VERBATIM
)
add_dependencies(check-firmware firmware-test-inputs)
add_dependencies(firmware-test-inputs rd32i-sim llvm-mc llvm-objcopy)

get_property(sram_bytes GLOBAL PROPERTY "DOOM_CPU_SOC.${rd32i_sim_profile}.STACK_SIZE")
add_test(NAME firmware.stack-reservation COMMAND "${CMAKE_COMMAND}"
    "-DMC=${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-mc"
    "-DLLD=${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/lld"
    "-DSCRIPT=${PROJECT_SOURCE_DIR}/firmware/runtime/rom.ld"
    "-DMAP_DIR=${PROJECT_BINARY_DIR}/targets/stack-rom"
    "-DWORK=${PROJECT_BINARY_DIR}/targets/stack-rom/boundary"
    "-DSRAM_BYTES=${sram_bytes}"
    -P "${CMAKE_CURRENT_LIST_DIR}/check_stack.cmake"
)
set_tests_properties(firmware.stack-reservation PROPERTIES LABELS firmware)

function(doom_cpu_add_firmware_case target rom profile test expected_line expected_sha256)
    get_property(runner GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.RUNNER")
    if(NOT runner)
        message(FATAL_ERROR "No firmware test runner for SoC profile '${profile}'")
    endif()
    get_target_property(simulator ${runner} DOOM_CPU_RUNNER_EXECUTABLE)
    add_test(NAME "${test}" COMMAND "${CMAKE_COMMAND}"
        "-DSIM=${simulator}" "-DROM=${rom}"
        "-DEXPECTED_LINE=${expected_line}" "-DEXPECTED_SHA256=${expected_sha256}"
        -P "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/check_output.cmake"
    )
    set_tests_properties("${test}" PROPERTIES LABELS firmware)
    add_dependencies(firmware-test-inputs ${target} ${runner})
endfunction()
