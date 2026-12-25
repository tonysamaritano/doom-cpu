function(doom_cpu_add_firmware_runner target profile)
    cmake_parse_arguments(PARSE_ARGV 2 RUNNER "" "APP;EXECUTABLE" "")
    if(DEFINED RUNNER_UNPARSED_ARGUMENTS OR DEFINED RUNNER_KEYWORDS_MISSING_VALUES)
        message(FATAL_ERROR "Invalid firmware runner declaration for '${target}'")
    endif()
    if(NOT RUNNER_APP AND NOT RUNNER_EXECUTABLE)
        set(RUNNER_APP "${CMAKE_CURRENT_FUNCTION_LIST_DIR}")
        set(RUNNER_EXECUTABLE rd32i_sim)
        # Firmware tests use the standard runner CLI for the profile.
        set_property(GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.RUNNER" "${target}")
    elseif(NOT RUNNER_APP OR NOT RUNNER_EXECUTABLE)
        message(FATAL_ERROR "Firmware runner '${target}' requires APP and EXECUTABLE together")
    endif()
    doom_cpu_add_simulation(${target} DESIGN risc_doom_soc CONFIG ${profile} APP "${RUNNER_APP}")
    set_property(
        TARGET ${target}
        PROPERTY
            DOOM_CPU_RUNNER_EXECUTABLE
                "${PROJECT_BINARY_DIR}/targets/${target}/app/${RUNNER_EXECUTABLE}"
    )
endfunction()
doom_cpu_add_firmware_runner(rd32i-sim rd32i-base)
doom_cpu_add_firmware_runner(rd32im-base-sim rd32im-base)
doom_cpu_add_firmware_runner(rd32imd-base-sim rd32imd-base)
doom_cpu_add_firmware_runner(rd32im-doom-sim rd32im-doom)
if(BUILD_TESTING)
    doom_cpu_add_firmware_runner(test-tp0-sim test-tp0)
    doom_cpu_add_firmware_runner(test-tp1-sim rd32imd-tp1-chip)
endif()
get_property(rd32i_sim_profile TARGET rd32i-sim PROPERTY DOOM_CPU_SIM_CONFIG)
get_target_property(RD32I_SIM_EXECUTABLE rd32i-sim DOOM_CPU_RUNNER_EXECUTABLE)

# Preserve the documented executable and its no-argument boot path.
set(boot_app_dir "${PROJECT_BINARY_DIR}/targets/boot-ok-sim/app")
set(boot_launcher "${CMAKE_CURRENT_LIST_DIR}/boot_ok_sim.sh")
add_custom_command(
    OUTPUT "${boot_app_dir}/boot_ok_sim"
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${boot_app_dir}"
    COMMAND "${CMAKE_COMMAND}" -E copy "${boot_launcher}" "${boot_app_dir}/boot_ok_sim"
    DEPENDS "${boot_launcher}"
    VERBATIM
)
add_custom_target(boot-ok-sim DEPENDS "${boot_app_dir}/boot_ok_sim")
add_dependencies(boot-ok-sim rd32i-sim boot-ok-rom)

if(BUILD_TESTING)
    get_property(rom_size GLOBAL PROPERTY "DOOM_CPU_SOC.${rd32i_sim_profile}.ROM_SIZE")
    foreach(
        test
        IN
        ITEMS
            missing
            empty
            at_limit
            over_limit
            observation
            timeout
            measure
            measure_incomplete
            framebuffer
            framebuffer_bounds
            framebuffer_unwritable
            spi_lcd_no_frame
            spi_lcd_conflicting_sources
            stop_line_timeout
    )
        add_test(
            NAME rd32i_sim.${test}
            COMMAND
                "${CMAKE_COMMAND}" "-DSIM=${RD32I_SIM_EXECUTABLE}" "-DCASE=${test}"
                "-DROM_SIZE=${rom_size}" "-DLLVM_BIN_DIR=${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin"
                "-DTEST_DIR=${PROJECT_BINARY_DIR}/targets/rd32i-sim/tests/${test}" -P
                "${CMAKE_CURRENT_LIST_DIR}/check_runner.cmake"
        )
        set_tests_properties(rd32i_sim.${test} PROPERTIES LABELS rtl-firmware)
    endforeach()
endif()
