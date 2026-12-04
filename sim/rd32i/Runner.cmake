doom_cpu_add_simulation(rd32i-sim DESIGN risc_doom_soc CONFIG rd32i-base APP "${CMAKE_CURRENT_LIST_DIR}")
doom_cpu_add_simulation(rd32im-base-sim DESIGN risc_doom_soc CONFIG rd32im-base APP "${CMAKE_CURRENT_LIST_DIR}")
get_property(rd32i_sim_profile TARGET rd32i-sim PROPERTY DOOM_CPU_SIM_CONFIG)
set(RD32I_SIM_EXECUTABLE "${PROJECT_BINARY_DIR}/targets/rd32i-sim/app/rd32i_sim")

# Preserve the documented executable and its no-argument boot path.
set(boot_app_dir "${PROJECT_BINARY_DIR}/targets/boot-ok-sim/app")
set(boot_launcher "${CMAKE_CURRENT_LIST_DIR}/boot_ok_sim.sh")
add_custom_command(OUTPUT "${boot_app_dir}/boot_ok_sim"
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${boot_app_dir}"
    COMMAND "${CMAKE_COMMAND}" -E copy "${boot_launcher}" "${boot_app_dir}/boot_ok_sim"
    DEPENDS "${boot_launcher}"
    VERBATIM)
add_custom_target(boot-ok-sim DEPENDS "${boot_app_dir}/boot_ok_sim")
add_dependencies(boot-ok-sim rd32i-sim)

if(BUILD_TESTING)
    get_property(rom_size GLOBAL PROPERTY "DOOM_CPU_SOC.${rd32i_sim_profile}.ROM_SIZE")
    foreach(test IN ITEMS missing empty at_limit over_limit observation timeout measure measure_incomplete)
        add_test(NAME rd32i_sim.${test} COMMAND "${CMAKE_COMMAND}"
            "-DSIM=${RD32I_SIM_EXECUTABLE}" "-DCASE=${test}" "-DROM_SIZE=${rom_size}"
            "-DTEST_DIR=${PROJECT_BINARY_DIR}/targets/rd32i-sim/tests/${test}"
            -P "${CMAKE_CURRENT_LIST_DIR}/check_runner.cmake")
        set_tests_properties(rd32i_sim.${test} PROPERTIES LABELS firmware)
    endforeach()
endif()
