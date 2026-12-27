# Called in the game build scope so test links use the production objects.
function(nuttx_game_tests target)
    # Link test hooks separately against the unmodified game objects.
    function(link_game_test name)
        set(image "${target}-${name}")
        # Test state such as the walk recorder belongs to the application.
        set(object "${image}.deferred")
        list(TRANSFORM ARGN PREPEND "--wrap=" OUTPUT_VARIABLE hooks)
        doom_cpu_compile_source(
            "${object}"
            "${PROJECT_SOURCE_DIR}/tests/firmware/nuttx_doom-${name}.c"
            "${output}"
            O2
            OPTIONS ${options} "-I${PROJECT_SOURCE_DIR}/tests/software"
            DEPENDS ${provider} "${FLAGS}"
        )
        doom_cpu_link_rom(
            "${image}"
            "${output}"
            "${SCRIPT}"
            INPUTS "${output}/${object}.o" ${inputs}
            OPTIONS ${LINK_OPTIONS} ${hooks}
        )
    endfunction()
    set(sim_dir "${PROJECT_BINARY_DIR}/targets")
    if(BUILD_TESTING)
        link_game_test(walk console_buttons_start D_Display I_WaitVBL)
        get_target_property(handoff ${provider} NUTTX_HANDOFF)
        get_target_property(marker ${provider} NUTTX_NSH_MARKER)
        set(runner arty-console-sim)
        if("lcd" IN_LIST instances)
            set(runner arty-console-lcd-sim)
        endif()
        add_custom_target(
            check-${target}-handoff
            COMMAND
                "${Python3_EXECUTABLE}" -I -B
                "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_limit.py"
                "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin" "${SCRIPT}" "${output}/${target}.bin"
            COMMAND
                "${Python3_EXECUTABLE}" -I -B
                "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_nsh.py" handoff ${handoff}
                "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump" "${output}/${target}.bin"
                "${sim_dir}/${runner}/app/arty_game_sim" --console "${output}/${target}.bin"
                --preload --stop-on-line "${marker}" --cycles 26000000
            WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
            DEPENDS ${target} ${runner} arty-console-preload-rom
            VERBATIM
        )
    endif()
    if("lcd" IN_LIST instances)
        # The functional interpreter models the headless console only.
        if(BUILD_TESTING)
            get_target_property(headless nuttx-doom DOOM_CPU_FIRMWARE_ROM)
            set(lcd_inputs
                "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
                "${headless}"
                "${output}/${target}.bin"
            )
            set(lcd_sim
                "${sim_dir}/arty-console-lcd-sim/app/arty_game_sim"
                "$<TARGET_FILE:doom-level-test>"
                "${doomgeneric_wad}"
            )
            set(lcd_deps ${target} check-nuttx-doom arty-console-lcd-sim doom-level-test)
            set(pickup
                "${Python3_EXECUTABLE}"
                -I
                -B
                "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_lcd.py"
                ${lcd_inputs}
                ${lcd_sim}
            )
            add_custom_target(
                check-${target}-upload-rtl
                COMMAND ${pickup} --upload
                WORKING_DIRECTORY "${sim_dir}/arty-game-rom"
                DEPENDS ${lcd_deps} arty-game-rom
                VERBATIM
            )
            list(APPEND lcd_deps arty-console-preload-rom)
            add_custom_target(
                check-${target}-rtl
                COMMAND
                    ${pickup} --preload "${output}/${target}-walk.bin"
                    "${sim_dir}/arty-console-sim/app/arty_game_sim"
                WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
                DEPENDS
                    ${lcd_deps}
                    check-${target}-handoff
                    "${output}/${target}-walk.bin"
                    "${sim_dir}/nuttx-doom/nuttx-doom-walk.bin"
                    arty-console-sim
                VERBATIM
            )
            link_game_test(cancel DG_DrawFrame)
            add_custom_target(
                check-${target}-kill-rtl
                COMMAND
                    "${Python3_EXECUTABLE}" -I -B
                    "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_lcd_kill.py" ${lcd_inputs}
                    "${output}/${target}-cancel.bin" ${lcd_sim}
                WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
                DEPENDS ${lcd_deps} "${output}/${target}-cancel.bin"
                VERBATIM
            )
        endif()
        return()
    endif()
    link_game_test(
        error
        doom_run
        I_StartFrame
        console_advance
        R_DrawMasked
        console_drain_tp1
    )
    add_custom_target(
        check-${target}
        COMMAND
            "${Python3_EXECUTABLE}" -I -B "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_doom.py"
            "${VERSION}" "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump" "${output}/${target}.bin"
            "${doomgeneric_wad}" "${output}/${target}-error.bin" "$<TARGET_FILE:rd32-interpreter>"
            --profile "${PROFILE}" --max-steps 250000000 --stop-on-line ShellBack
        DEPENDS ${target} "${output}/${target}-error.bin" rd32-interpreter
        VERBATIM
    )
    # The direct-launch ROM is a test fixture.
    if(NOT BUILD_TESTING)
        return()
    endif()
    link_game_test(demo1 doom_run I_GetTime I_GetTimeMS)
    add_custom_target(${target}-demo1 DEPENDS ${target} "${output}/${target}-demo1.bin")
    foreach(length IN ITEMS short full)
        set(name check-${target}-demo1)
        if(length STREQUAL "short")
            string(APPEND name "-short")
        endif()
        add_custom_target(
            ${name}-rtl
            COMMAND
                "${Python3_EXECUTABLE}" -I -B
                "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_demo1.py" "${VERSION}"
                "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump" "${output}/${target}-demo1.bin"
                "${sim_dir}/arty-console-sim/app/arty_game_sim" "${demo1_reference}/hashes.bin"
                "${CMAKE_CURRENT_SOURCE_DIR}/demo1-pins.json" "${length}"
            WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
            DEPENDS ${target}-demo1 arty-console-sim arty-console-preload-rom arty-demo1-reference
            VERBATIM
        )
    endforeach()
    link_game_test(setup doom_prepare_memory memcpy doom_run)
    add_custom_target(
        check-${target}-setup
        COMMAND
            "${Python3_EXECUTABLE}" -I -B
            "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_setup.py" "${VERSION}"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump" "${output}/${target}.bin"
            "${output}/${target}-setup.bin" "${sim_dir}/arty-console-sim/app/arty_game_sim"
        WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
        DEPENDS
            check-${target}
            "${output}/${target}-setup.bin"
            arty-console-sim
            arty-console-preload-rom
        VERBATIM
    )
    set(walk
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_walk.py"
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        "${output}/${target}.bin"
        "${output}/${target}-walk.bin"
        "$<TARGET_FILE:doom-level-test>"
        "${doomgeneric_wad}"
    )
    add_custom_target(
        check-${target}-walk
        COMMAND ${walk} "$<TARGET_FILE:rd32-interpreter>" --profile "${PROFILE}"
        DEPENDS check-${target} "${output}/${target}-walk.bin" doom-level-test
        VERBATIM
    )
    add_custom_target(
        check-${target}-walk-rtl
        COMMAND ${walk} "${sim_dir}/arty-console-sim/app/arty_game_sim"
        WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
        DEPENDS check-${target}-walk arty-console-sim arty-console-preload-rom
        VERBATIM
    )
    add_custom_target(
        check-${target}-rtl
        COMMAND
            "${Python3_EXECUTABLE}" -I -B
            "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_doom_rtl.py"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump" "${output}/${target}.bin"
            "${output}/${target}-error.bin" "${sim_dir}/arty-console-sim/app/arty_game_sim"
            "$<TARGET_FILE:doom-level-test>" "${doomgeneric_wad}"
        WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
        DEPENDS
            check-${target}-handoff
            check-${target}-setup
            arty-console-sim
            arty-console-preload-rom
            doom-level-test
        VERBATIM
    )
endfunction()
