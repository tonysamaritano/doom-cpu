# The renderer and guest link come from the configured console. Tests own
# the host fixtures and the extra stress link and never change the guest.
function(add_tbt_tests name out ui)
    cmake_parse_arguments(
        PARSE_ARGV 3
        test
        ""
        "WAD;SCRIPT;SLOT;ART;METER;MARK"
        "PREVIEW;HOST_DEFINITIONS;GUEST_OPTIONS;GUEST_DEPENDS;LINK_INPUTS;LINK_OPTIONS"
    )
    if(test_UNPARSED_ARGUMENTS)
        message(FATAL_ERROR "Unknown launcher test inputs: ${test_UNPARSED_ARGUMENTS}")
    endif()
    set(tests "${CMAKE_CURRENT_FUNCTION_LIST_DIR}")
    set(board "${PROJECT_SOURCE_DIR}/firmware/nuttx/boards/common")

    # Render the same scene on the host. The pin test drives the production guest.
    add_executable(tbt-preview EXCLUDE_FROM_ALL ${test_PREVIEW} "${tests}/tbt_preview.c")
    target_include_directories(tbt-preview PRIVATE "${ui}" "${test_ART}" "${board}")
    target_compile_definitions(tbt-preview PRIVATE ${test_HOST_DEFINITIONS})

    # Check the splash and Home at the panel pins before the longer tour.
    nuttx_game_check(
        check-nuttx-tbt-uac-boot-rtl
        nuttx-rtl
        360
        CI
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${tests}/check_tbt.py"
            --boot
            "${PROJECT_BINARY_DIR}/targets"
            "${out}/${name}.bin"
            "$<TARGET_FILE:tbt-preview>"
        DEPENDS ${name} tbt-preview arty-console-stream-tft-sim arty-console-preload-rom
    )

    # Local only. This longer tour exercises the monitor, both interactive
    # shell waits and all destination transitions beyond the hosted Home path.
    nuttx_game_check(
        check-nuttx-tbt-rtl
        nuttx-rtl
        1200
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${tests}/check_tbt.py"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
            "${PROJECT_BINARY_DIR}/targets"
            "${out}/${name}.bin"
            "$<TARGET_FILE:tbt-preview>"
        DEPENDS ${name} tbt-preview arty-console-stream-tft-sim arty-console-preload-rom
    )

    add_test(
        NAME doom.tbt.preview
        COMMAND
            "${Python3_EXECUTABLE}" -I -B "${tests}/check_tbt.py" --preview
            "$<TARGET_FILE:tbt-preview>"
    )
    add_test(
        NAME doom.tbt.deferred
        COMMAND
            "${Python3_EXECUTABLE}" -I -B "${tests}/check_tbt_deferred.py"
            "${PROJECT_SOURCE_DIR}/firmware/nuttx/check_deferred.py"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin" "${out}"
    )
    set_tests_properties(
        doom.tbt.preview
        doom.tbt.deferred
        PROPERTIES LABELS "doom;guest-ci" TIMEOUT 60
    )
    add_custom_target(tbt-deferred-inputs DEPENDS llvm-mc llvm-objdump)

    # Fault injection is confined to a second link. Production objects are unchanged.
    set(stress "${name}-stress")
    doom_cpu_compile_source(
        "${stress}"
        "${tests}/tbt_stress.c"
        "${out}"
        O2
        OPTIONS ${test_GUEST_OPTIONS} "-I${ui}"
        DEPENDS ${test_GUEST_DEPENDS}
    )
    set(fakes
        rd32_devices_register
        launcher_home
        launcher_error
        launcher_wait
        doom_stack_start
        doom_prepare_memory
        doom_run
        waitpid
        doom_release
        game_heap_close
    )
    list(TRANSFORM fakes PREPEND "--wrap=")
    doom_cpu_link_rom(
        "${stress}"
        "${out}"
        "${test_SCRIPT}"
        INPUTS "${out}/${stress}.o" ${test_LINK_INPUTS}
        OPTIONS ${test_LINK_OPTIONS} ${fakes}
    )
    add_custom_target(${stress} DEPENDS ${name} "${out}/${stress}.bin")

    nuttx_game_check(
        check-nuttx-tbt-devices-rtl
        nuttx-rtl
        180
        CI
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${tests}/check_tbt_devices.py"
            "${PROJECT_BINARY_DIR}/targets"
            "${out}/${name}.bin"
            "${out}/${stress}.bin"
        DEPENDS ${stress} arty-console-stream-tft-sim arty-power-tft-sim arty-console-preload-rom
    )

    # Keep non-product release identities and altered palettes in a test link.
    set(switch "${name}-switch")
    doom_cpu_compile_source(
        "${switch}"
        "${tests}/tbt_switch.c"
        "${out}"
        O2
        OPTIONS ${test_GUEST_OPTIONS} "-I${ui}"
        DEPENDS ${test_GUEST_DEPENDS}
    )
    doom_cpu_link_rom(
        "${switch}"
        "${out}"
        "${test_SCRIPT}"
        INPUTS "${out}/${switch}.o" ${test_LINK_INPUTS}
        OPTIONS ${test_LINK_OPTIONS} --wrap=launcher_wait --wrap=home_drawn
    )
    add_custom_target(${switch} DEPENDS ${name} "${out}/${switch}.bin")
    nuttx_game_check(
        check-nuttx-tbt-switch-rtl
        nuttx-rtl
        1500
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${tests}/check_tbt_switch.py"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
            "${PROJECT_BINARY_DIR}/targets"
            "${out}/${switch}.bin"
        DEPENDS ${switch} arty-console-stream-tft-sim arty-console-preload-rom
    )

    # Local comparison against the pre-driver cycle budgets. Replays a full
    # second of the production game on each of the two TFT configurations.
    nuttx_game_check(
        check-nuttx-tbt-pace-rtl
        nuttx-rtl
        1200
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${tests}/check_tbt_pace.py"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
            "${PROJECT_BINARY_DIR}/targets"
            "${out}/${name}.bin"
            "${CACHED_CPU_HZ}"
        DEPENDS ${name} arty-console-stream-tft-sim arty-power-tft-sim arty-console-preload-rom
    )

    foreach(
        check
        IN
        ITEMS sessions stress viewer home rejoin
    )
        set(image "${out}/${name}.bin")
        set(extra "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump")
        set(input ${name})
        set(preview "")
        set(lane 1800)
        if(check STREQUAL "home")
            set(lane 3600 CI)
        endif()
        # Local extensions to the hosted pause, quit, kill and relaunch run.
        # sessions checks four full games and heap history. stress links a second
        # executable with 1000 simulated exits. viewer and rejoin run additional
        # interactive MII clients to check disconnects during those transitions.
        if(check STREQUAL "home" OR check STREQUAL "sessions")
            list(APPEND input tbt-preview)
            set(preview "$<TARGET_FILE:tbt-preview>")
        endif()
        if(check STREQUAL "stress")
            set(input ${stress})
            set(image "${out}/${stress}.bin")
            set(extra "")
        endif()
        nuttx_game_check(
            check-nuttx-tbt-${check}-rtl
            nuttx-rtl
            ${lane}
            COMMAND
                "${Python3_EXECUTABLE}"
                -I
                -B
                "${tests}/check_tbt_${check}.py"
                ${extra}
                "${PROJECT_BINARY_DIR}/targets"
                "${image}"
                ${preview}
            DEPENDS ${input} arty-console-stream-tft-sim arty-console-preload-rom
        )
    endforeach()

    add_executable(
        tbt-ownership-test
        EXCLUDE_FROM_ALL
        "${tests}/tbt_host/ownership.c"
        "${ui}/foreground.c"
    )
    target_link_libraries(tbt-ownership-test PRIVATE button-stream-native)
    target_compile_definitions(tbt-ownership-test PRIVATE TBT_LAUNCHER)
    target_include_directories(
        tbt-ownership-test
        PRIVATE
            "${tests}/tbt_host"
            "${ui}"
            "${CMAKE_CURRENT_SOURCE_DIR}"
            "${PROJECT_SOURCE_DIR}/firmware/examples/arty-game-boot"
            "${PROJECT_SOURCE_DIR}/src/doom-stream"
    )
    set_target_properties(tbt-ownership-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${out}")
    add_test(NAME doom.tbt.ownership COMMAND tbt-ownership-test)

    add_executable(
        tbt-images-test
        EXCLUDE_FROM_ALL
        "${tests}/tbt_host/images.c"
        "${ui}/session.c"
        "${ui}/image_file.c"
    )
    target_include_directories(
        tbt-images-test
        PRIVATE "${tests}/tbt_host/session" "${ui}" "${ui}/../apps" "${CMAKE_CURRENT_SOURCE_DIR}"
    )
    set_target_properties(tbt-images-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${out}")
    add_dependencies(tbt-images-test doomgeneric-wad)
    add_test(NAME doom.tbt.images COMMAND tbt-images-test "${test_WAD}")
    set_tests_properties(doom.tbt.images PROPERTIES LABELS "doom;guest-ci" TIMEOUT 60)

    # Share native Doom with the level tests. Only the input adapter is TBT-specific.
    add_executable(
        tbt-home-test
        EXCLUDE_FROM_ALL
        "${tests}/tbt_host/play.c"
        "${ui}/foreground.c"
        console_home.c
        console_buttons.c
        console_game.c
    )
    target_link_libraries(tbt-home-test PRIVATE doom-console-native button-stream-native)
    target_compile_definitions(
        tbt-home-test
        PRIVATE TBT_LAUNCHER malloc=sample_alloc free=sample_free
    )
    target_include_directories(
        tbt-home-test
        PRIVATE
            "${tests}/tbt_host"
            "${ui}"
            "${PROJECT_SOURCE_DIR}/tests/software"
            "${PROJECT_SOURCE_DIR}/firmware/examples/arty-game-boot"
    )
    set_target_properties(tbt-home-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${out}")
    add_dependencies(tbt-home-test doomgeneric-wad)
    add_test(NAME doom.tbt.home COMMAND tbt-home-test "${test_WAD}")
    set_tests_properties(
        doom.tbt.home
        doom.tbt.ownership
        PROPERTIES LABELS "doom;guest-ci" TIMEOUT 60
    )

    add_executable(
        tbt-power-test
        EXCLUDE_FROM_ALL
        "${tests}/tbt_host/instruments.c"
        "${ui}/telemetry.c"
        "${board}/meter.c"
        "${board}/rd32_devices.c"
        "${ui}/devices.c"
        "${tests}/tbt_host/devices.c"
        "${ui}/power.c"
        "${ui}/monitor.c"
        "${test_MARK}"
    )
    target_include_directories(
        tbt-power-test
        PRIVATE
            "${ui}"
            "${test_ART}"
            "${test_METER}"
            "${tests}/tbt_host"
            "${tests}/tbt_host/os"
            "${board}"
            "${PROJECT_SOURCE_DIR}/firmware/examples/arty-game-boot"
    )
    target_compile_definitions(tbt-power-test PRIVATE ${test_HOST_DEFINITIONS})
    set_target_properties(tbt-power-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${out}")
    add_test(NAME doom.tbt.power COMMAND tbt-power-test)
    set_tests_properties(doom.tbt.power PROPERTIES LABELS "doom;guest-ci" TIMEOUT 60)

    # Local only. Serial NOR reads for the normal and two damaged slots add
    # three full offline boots. Hosted Home runs the same menu from DDR.
    nuttx_game_check(
        check-nuttx-tbt-cold-rtl
        nuttx-rtl
        2400
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${tests}/check_tbt_cold.py"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
            "${PROJECT_BINARY_DIR}/targets"
            "${test_SLOT}"
            "$<TARGET_FILE:tbt-preview>"
        DEPENDS arty-tbt-slot tbt-preview arty-flash-stream-tft-sim arty-flash-rom
    )
endfunction()
