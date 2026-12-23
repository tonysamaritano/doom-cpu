include("${PROJECT_SOURCE_DIR}/cmake/flows/simulation/VerilatorOptions.cmake")

ExternalProject_Get_Property(verilator INSTALL_DIR)
set(soc_lint_verilator "${INSTALL_DIR}/bin/verilator")
set(soc_lint_dir "${PROJECT_BINARY_DIR}/targets/soc-lint")
get_property(soc_profiles GLOBAL PROPERTY DOOM_CPU_SOC_PROFILES)
foreach(profile IN LISTS soc_profiles)
    doom_cpu_resolve_design(risc_doom_soc "${profile}" design)
    doom_cpu_verilator_lint_command(
        design
        "${soc_lint_verilator}"
        "${soc_lint_dir}/${profile}"
        lint
    )
    add_test(NAME soc.lint.${profile} COMMAND ${lint})
    set_tests_properties(soc.lint.${profile} PROPERTIES LABELS soc-lint)
endforeach()

add_test(
    NAME soc.lint.reject-bad-profile
    COMMAND
        "${CMAKE_COMMAND}" -DCHECK_BAD_LINT=ON "-DVERILATOR=${soc_lint_verilator}"
        "-DWORK=${soc_lint_dir}/reject-bad-profile" -P "${CMAKE_CURRENT_LIST_DIR}/SocProfiles.cmake"
)
set_tests_properties(soc.lint.reject-bad-profile PROPERTIES LABELS soc-lint)
add_test(
    NAME soc.lint.cached-windows
    COMMAND "${CMAKE_COMMAND}" -P "${CMAKE_CURRENT_LIST_DIR}/CachedWindows.cmake"
)
set_tests_properties(soc.lint.cached-windows PROPERTIES LABELS soc-lint)
