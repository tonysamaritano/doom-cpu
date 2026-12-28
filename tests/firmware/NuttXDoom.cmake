# Manual targets can run prerequisites. CTest builds only inputs and orders
# consumers of the interpreter transcript with a fixture.
function(nuttx_game_check name suite seconds)
    cmake_parse_arguments(
        PARSE_ARGV 3
        run
        "CI"
        "WORKING_DIRECTORY"
        "COMMAND;DEPENDS;CHECKS;PROPERTIES"
    )
    if(NOT run_WORKING_DIRECTORY)
        set(run_WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}")
    endif()
    add_custom_target(
        ${name}
        COMMAND ${run_COMMAND}
        WORKING_DIRECTORY "${run_WORKING_DIRECTORY}"
        DEPENDS ${run_DEPENDS} ${run_CHECKS}
        VERBATIM
    )
    if(NOT TARGET nuttx-test-inputs)
        return()
    endif()
    string(REGEX REPLACE "^check-" "" test "${name}")
    add_custom_target(${test}-inputs DEPENDS ${run_DEPENDS})
    set(ci_inputs "")
    if(suite STREQUAL "nuttx")
        add_dependencies(nuttx-interpreter-inputs ${test}-inputs)
    elseif(run_CI)
        set(ci_inputs CI_INPUTS ${test}-inputs)
    else()
        add_dependencies(nuttx-test-inputs ${test}-inputs)
    endif()
    nuttx_register(
        ${test}
        ${suite}
        ${seconds}
        ${ci_inputs}
        PROPERTIES RESOURCE_LOCK nuttx-game ${run_PROPERTIES}
        WORKING_DIRECTORY "${run_WORKING_DIRECTORY}"
        COMMAND ${run_COMMAND}
    )
endfunction()

# Called in the game build scope so test links use the production objects.
function(nuttx_game_tests target)
    # Link test hooks separately against the unmodified game objects.
    function(link_game_test name)
        set(image "${target}-${name}")
        cmake_parse_arguments(PARSE_ARGV 1 test "EARLY" "" "")
        # Kernel hooks run before the deferred game state is initialized.
        set(object "${image}")
        if(NOT test_EARLY)
            string(APPEND object ".deferred")
        endif()
        list(TRANSFORM test_UNPARSED_ARGUMENTS PREPEND "--wrap=" OUTPUT_VARIABLE hooks)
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
    function(demo_replay runner)
        link_game_test(demo1 doom_run I_GetTime I_GetTimeMS)
        add_custom_target(${target}-demo1 DEPENDS ${target} "${output}/${target}-demo1.bin")
        foreach(length IN ITEMS short full)
            set(name check-${target}-demo1)
            set(suite nuttx-long 10800)
            if(length STREQUAL "short")
                string(APPEND name "-short")
                set(suite nuttx-rtl 1200)
            endif()
            nuttx_game_check(
                ${name}-rtl
                ${suite}
                COMMAND
                    "${Python3_EXECUTABLE}"
                    -I
                    -B
                    "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_demo1.py"
                    "${VERSION}"
                    "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
                    "${output}/${target}-demo1.bin"
                    "${sim_dir}/${runner}/app/arty_game_sim"
                    "${demo1_reference}/hashes.bin"
                    "${CMAKE_CURRENT_SOURCE_DIR}/demo1-pins.json"
                    "${length}"
                WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
                DEPENDS ${target}-demo1 ${runner} arty-console-preload-rom arty-demo1-reference
            )
        endforeach()
    endfunction()
    if("ethernet" IN_LIST instances)
        if(BUILD_TESTING)
            demo_replay(arty-console-stream-sim)
            block()
                list(PREPEND inputs "${output}/autostart.o")
                link_game_test(
                    offline
                    EARLY
                    readline_fd_ex
                    rd32_ethernet_register
                    remote_start
                    socket
                    bind
                    listen
                    close
                )
            endblock()
            set(checks "${PROJECT_SOURCE_DIR}/tests/firmware")
            set(python "${Python3_EXECUTABLE}" -I -B)
            set(dump "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump")
            set(game "${output}/${flash_guest}.bin")
            foreach(mirror IN ITEMS pico tft)
                set(suffix "")
                set(hosted "")
                set(live_timeout 1800)
                if(mirror STREQUAL "tft")
                    set(suffix "-tft")
                    set(hosted CI)
                    set(live_timeout 3180)
                endif()
                set(runner arty-console-stream${suffix}-sim)
                set(peer
                    "${dump}"
                    "${game}"
                    "${sim_dir}/${runner}/app/arty_game_sim"
                    "${sim_dir}/arty-console-preload-rom"
                    ${mirror}
                )
                set(inputs ${slot_target} ${runner} arty-console-preload-rom)
                set(boot
                    ${python}
                    "${checks}/check_stream_boot.py"
                    "${dump}"
                    "${sim_dir}"
                    "${game}"
                    "${slot}"
                    ${mirror}
                )
                set(flash_inputs ${inputs} arty-flash-rom arty-flash-stream${suffix}-sim)
                nuttx_game_check(
                    check-${target}-live${suffix}-rtl
                    nuttx-rtl
                    ${live_timeout}
                    ${hosted}
                    COMMAND ${python} "${checks}/check_stream.py" ${peer}
                    DEPENDS ${inputs}
                )
                nuttx_game_check(
                    check-nuttx-flash-stream${suffix}
                    nuttx-long
                    3600
                    ${hosted}
                    COMMAND ${boot}
                    DEPENDS ${flash_inputs}
                )
                if(mirror STREQUAL "tft")
                    nuttx_game_check(
                        check-${target}-offline-rtl
                        nuttx-rtl
                        1800
                        COMMAND
                            ${python}
                            "${checks}/check_stream_offline.py"
                            "${dump}"
                            "${output}/${target}-offline.bin"
                            "${sim_dir}/${runner}/app/arty_game_sim"
                            "${sim_dir}/arty-console-preload-rom"
                        DEPENDS ${inputs} "${output}/${target}-offline.bin"
                    )
                    nuttx_game_check(
                        check-${target}-stall-rtl
                        nuttx-rtl
                        900
                        CI
                        COMMAND ${python} "${checks}/check_stream_stall.py" ${peer}
                        DEPENDS ${inputs}
                    )
                    nuttx_game_check(
                        check-${target}-slow-rtl
                        nuttx-rtl
                        1800
                        COMMAND ${python} "${checks}/check_stream.py" ${peer} --mii-10
                        DEPENDS ${inputs}
                    )
                    nuttx_game_check(
                        check-nuttx-flash-stream-stopped
                        nuttx-long
                        3600
                        COMMAND ${boot} stopped
                        DEPENDS ${flash_inputs}
                    )
                endif()
            endforeach()
        endif()
        return()
    endif()
    if(BUILD_TESTING)
        link_game_test(walk console_buttons_start D_Display I_WaitVBL)
        get_target_property(handoff ${provider} NUTTX_HANDOFF)
        get_target_property(marker ${provider} NUTTX_NSH_MARKER)
        set(runner arty-console-sim)
        if("lcd" IN_LIST instances)
            set(runner arty-console-lcd-sim)
        endif()
        set(limit
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_limit.py"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin"
            "${SCRIPT}"
            "${output}/${target}.bin"
        )
        set(boot
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_nsh.py"
            handoff
            ${handoff}
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
            "${output}/${target}.bin"
            "${sim_dir}/${runner}/app/arty_game_sim"
            --console
            "${output}/${target}.bin"
            --preload
            --stop-on-line
            "${marker}"
            --cycles
            26000000
        )
        set(preload "${sim_dir}/arty-console-preload-rom")
        set(deps ${target} ${runner} arty-console-preload-rom)
        add_custom_target(
            check-${target}-handoff
            COMMAND ${limit}
            COMMAND ${boot}
            WORKING_DIRECTORY "${preload}"
            DEPENDS ${deps}
            VERBATIM
        )
        if(TARGET nuttx-test-inputs)
            add_dependencies(nuttx-test-inputs ${deps})
            nuttx_register(
                ${target}-limit
                nuttx-rtl
                60
                WORKING_DIRECTORY "${preload}"
                COMMAND ${limit}
            )
            nuttx_register(
                ${target}-handoff
                nuttx-rtl
                900
                PROPERTIES RESOURCE_LOCK nuttx-game
                WORKING_DIRECTORY "${preload}"
                COMMAND ${boot}
            )
        endif()
    endif()
    if("lcd" IN_LIST instances)
        # The functional interpreter models the headless console only.
        if(BUILD_TESTING)
            nuttx_game_check(
                check-nuttx-flash-boot
                nuttx-long
                3600
                COMMAND
                    "${Python3_EXECUTABLE}"
                    -I
                    -B
                    "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_flash.py"
                    "${sim_dir}"
                    "${output}/${flash_guest}.bin"
                    "${slot}"
                DEPENDS
                    arty-flash-slot
                    arty-flash-rom
                    arty-flash-sim
                    arty-console-preload-rom
                    arty-console-lcd-sim
            )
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
            set(lcd_deps ${target} arty-console-lcd-sim doom-level-test)
            set(pickup
                "${Python3_EXECUTABLE}"
                -I
                -B
                "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_lcd.py"
                ${lcd_inputs}
                ${lcd_sim}
            )
            nuttx_game_check(
                check-${target}-upload-rtl
                nuttx-long
                10800
                PROPERTIES FIXTURES_REQUIRED nuttx-session
                COMMAND ${pickup} --upload
                WORKING_DIRECTORY "${sim_dir}/arty-game-rom"
                DEPENDS ${lcd_deps} arty-game-rom
                CHECKS check-nuttx-doom
            )
            list(APPEND lcd_deps arty-console-preload-rom)
            nuttx_game_check(
                check-${target}-rtl
                nuttx-long
                3600
                PROPERTIES FIXTURES_REQUIRED nuttx-session
                COMMAND
                    ${pickup}
                    --preload
                    "${output}/${target}-walk.bin"
                    "${sim_dir}/arty-console-sim/app/arty_game_sim"
                WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
                DEPENDS
                    ${lcd_deps}
                    "${output}/${target}-walk.bin"
                    "${sim_dir}/nuttx-doom/nuttx-doom-walk.bin"
                    arty-console-sim
                CHECKS check-nuttx-doom check-${target}-handoff
            )
            link_game_test(cancel DG_DrawFrame)
            nuttx_game_check(
                check-${target}-kill-rtl
                nuttx-rtl
                1200
                PROPERTIES FIXTURES_REQUIRED nuttx-session
                COMMAND
                    "${Python3_EXECUTABLE}"
                    -I
                    -B
                    "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_lcd_kill.py"
                    ${lcd_inputs}
                    "${output}/${target}-cancel.bin"
                    ${lcd_sim}
                WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
                DEPENDS ${lcd_deps} "${output}/${target}-cancel.bin"
                CHECKS check-nuttx-doom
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
    nuttx_game_check(
        check-${target}
        nuttx
        180
        PROPERTIES FIXTURES_SETUP nuttx-session
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_doom.py"
            "${VERSION}"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
            "${output}/${target}.bin"
            "${doomgeneric_wad}"
            "${output}/${target}-error.bin"
            "$<TARGET_FILE:rd32-interpreter>"
            --profile
            "${PROFILE}"
            --max-steps
            250000000
            --stop-on-line
            ShellBack
        DEPENDS ${target} "${output}/${target}-error.bin" rd32-interpreter
    )
    # The direct-launch ROM is a test fixture.
    if(NOT BUILD_TESTING)
        return()
    endif()
    demo_replay(arty-console-sim)
    link_game_test(setup doom_prepare_memory memcpy doom_run)
    nuttx_game_check(
        check-${target}-setup
        nuttx-rtl
        900
        PROPERTIES FIXTURES_REQUIRED nuttx-session
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_setup.py"
            "${VERSION}"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
            "${output}/${target}.bin"
            "${output}/${target}-setup.bin"
            "${sim_dir}/arty-console-sim/app/arty_game_sim"
        WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
        DEPENDS "${output}/${target}-setup.bin" arty-console-sim arty-console-preload-rom
        CHECKS check-${target}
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
    nuttx_game_check(
        check-${target}-walk
        nuttx
        180
        PROPERTIES FIXTURES_REQUIRED nuttx-session
        COMMAND ${walk} "$<TARGET_FILE:rd32-interpreter>" --profile "${PROFILE}"
        DEPENDS "${output}/${target}-walk.bin" doom-level-test
        CHECKS check-${target}
    )
    nuttx_game_check(
        check-${target}-walk-rtl
        nuttx-long
        3600
        PROPERTIES FIXTURES_REQUIRED nuttx-session
        COMMAND ${walk} "${sim_dir}/arty-console-sim/app/arty_game_sim"
        WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
        DEPENDS arty-console-sim arty-console-preload-rom
        CHECKS check-${target}-walk
    )
    nuttx_game_check(
        check-${target}-rtl
        nuttx-long
        3600
        PROPERTIES FIXTURES_REQUIRED nuttx-session
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_doom_rtl.py"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
            "${output}/${target}.bin"
            "${output}/${target}-error.bin"
            "${sim_dir}/arty-console-sim/app/arty_game_sim"
            "$<TARGET_FILE:doom-level-test>"
            "${doomgeneric_wad}"
        WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
        DEPENDS arty-console-sim arty-console-preload-rom doom-level-test
        CHECKS check-${target}-handoff check-${target}-setup
    )
endfunction()
