include("${PROJECT_SOURCE_DIR}/cmake/flows/simulation/VerilatorOptions.cmake")

ExternalProject_Get_Property(verilator INSTALL_DIR)
set(soc_lint_verilator "${INSTALL_DIR}/bin/verilator")
set(soc_lint_dir "${PROJECT_BINARY_DIR}/targets/soc-lint")
function(doom_cpu_add_soc_lint profile soc config)
    doom_cpu_resolve_design("${soc}" "${config}" design)
    doom_cpu_verilator_lint_command(
        design
        "${soc_lint_verilator}"
        "${soc_lint_dir}/${profile}"
        lint
    )
    add_test(NAME soc.lint.${profile} COMMAND ${lint})
    set_tests_properties(soc.lint.${profile} PROPERTIES LABELS soc-lint)
endfunction()
get_property(soc_profiles GLOBAL PROPERTY DOOM_CPU_SOC_PROFILES)
foreach(profile IN LISTS soc_profiles)
    get_property(soc GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.DESIGN")
    get_property(config GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.CONFIG")
    doom_cpu_add_soc_lint("${profile}" "${soc}" "${config}")
    get_property(
        chip
        GLOBAL
        PROPERTY "DOOM_CPU_DESIGN.risc_doom_chip.CONFIG.${profile}.DEFINES"
        SET
    )
    if(chip)
        doom_cpu_add_soc_lint("chip.${profile}" risc_doom_chip "${profile}")
    endif()
endforeach()

# A panel variant changes the hardware view without adding a firmware profile.
block()
    get_property(configs GLOBAL PROPERTY DOOM_CPU_DESIGN.arty_game_soc.CONFIGS)
    foreach(config IN LISTS configs)
        if(NOT TEST soc.lint.arty-${config})
            doom_cpu_add_soc_lint(arty-${config} arty_game_soc ${config})
        endif()
    endforeach()
endblock()

block()
    doom_cpu_resolve_design(arty_game_soc console-stream-tft design)
    set(design_PARAMETERS "")
    foreach(
        design_TOP
        IN
        ITEMS
            cached_soc
            cached_graphics
            lcd_controller
            lcd_scanout
            pico_lcd
            tft_scanout
            tft_8080
            indexed_scanout
    )
        set(test "soc.lint.reject-no-clock.${design_TOP}")
        doom_cpu_verilator_lint_command(
            design
            "${soc_lint_verilator}"
            "${soc_lint_dir}/${test}"
            lint
        )
        add_test(NAME ${test} COMMAND ${lint})
        set_tests_properties(
            ${test}
            PROPERTIES
                LABELS soc-lint
                PASS_REGULAR_EXPRESSION "/${design_TOP}[.]v:[^\n]*clock_hz_must_be_positive"
        )
    endforeach()
endblock()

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
