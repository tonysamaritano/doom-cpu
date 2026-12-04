include_guard(GLOBAL)

# The fast lane builds only guest images and a native host executable.
add_custom_target(firmware-test-inputs DEPENDS rd32-interpreter)
add_custom_target(rtl-firmware-test-inputs DEPENDS rd32i-sim llvm-mc llvm-objcopy)
add_custom_target(interpreter-test-inputs DEPENDS firmware-test-inputs)
foreach(lane IN ITEMS firmware rtl-firmware)
    add_custom_target(check-${lane}
        COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}"
            --label-regex "^${lane}$" --no-tests=error --output-on-failure
        DEPENDS ${lane}-test-inputs USES_TERMINAL VERBATIM)
endforeach()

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
set_tests_properties(firmware.stack-reservation PROPERTIES LABELS firmware-link)

function(doom_cpu_add_firmware_case target rom profile test expected_line expected_sha256)
    get_property(runner GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.RUNNER")
    set(expectation "-DROM=${rom}" "-DEXPECTED_LINE=${expected_line}" "-DEXPECTED_SHA256=${expected_sha256}")
    set(script "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/check_output.cmake")
    if(runner)
        get_target_property(rtl_sim ${runner} DOOM_CPU_RUNNER_EXECUTABLE)
        add_test(NAME "rtl.${test}" COMMAND "${CMAKE_COMMAND}" "-DSIM=${rtl_sim}" ${expectation} -P "${script}")
        set_tests_properties("rtl.${test}" PROPERTIES LABELS rtl-firmware)
        add_dependencies(rtl-firmware-test-inputs ${target} ${runner})
    endif()

    get_target_property(profiles rd32-interpreter DOOM_CPU_PROFILES)
    if(profile IN_LIST profiles)
        add_test(NAME "${test}" COMMAND "${CMAKE_COMMAND}"
            "-DSIM=$<TARGET_FILE:rd32-interpreter>" "-DPROFILE=${profile}" ${expectation} -P "${script}")
        set_tests_properties("${test}" PROPERTIES LABELS "firmware;interpreter")
        add_dependencies(firmware-test-inputs ${target})
    elseif(NOT runner)
        message(FATAL_ERROR "No firmware test runner for SoC profile '${profile}'")
    endif()
endfunction()
