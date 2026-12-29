# Render the same scene on the host. The pin test drives the production guest.
add_executable(
    tbt-preview
    EXCLUDE_FROM_ALL
    ${lvgl_sources}
    ${art}
    "${ui}/${renderer}.c"
    "${CMAKE_CURRENT_LIST_DIR}/tbt_preview.c"
)
target_include_directories(tbt-preview PRIVATE "${ui}" "${root}")
target_compile_definitions(tbt-preview PRIVATE ${facts} TBT_UI="${DOOM_CPU_TBT_UI}")

# Give each selected UI a short pin check, even when running without a WAD tour.
string(TOLOWER "${DOOM_CPU_TBT_UI}" variant)
nuttx_game_check(
    check-nuttx-tbt-${variant}-boot-rtl
    nuttx-rtl
    360
    CI
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${CMAKE_CURRENT_LIST_DIR}/check_tbt.py"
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
        "${CMAKE_CURRENT_LIST_DIR}/check_tbt.py"
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
        "$<TARGET_FILE:tbt-preview>"
    DEPENDS ${name} tbt-preview arty-console-stream-tft-sim arty-console-preload-rom
)

add_test(
    NAME doom.tbt.preview
    COMMAND
        "${Python3_EXECUTABLE}" -I -B "${CMAKE_CURRENT_LIST_DIR}/check_tbt.py" --preview
        "$<TARGET_FILE:tbt-preview>"
)
add_test(
    NAME doom.tbt.deferred
    COMMAND
        "${Python3_EXECUTABLE}" -I -B "${CMAKE_CURRENT_LIST_DIR}/check_tbt_deferred.py"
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
    "${CMAKE_CURRENT_LIST_DIR}/tbt_stress.c"
    "${out}"
    O2
    OPTIONS ${options} "-I${ui}"
    DEPENDS ${provider} "${FLAGS}" "${output}/soc.h"
)
set(fakes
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
    "${SCRIPT}"
    INPUTS "${out}/${stress}.o" ${objects} ${inputs}
    OPTIONS ${LINK_OPTIONS} --wrap=nsh_initialize ${fakes}
)
add_custom_target(${stress} DEPENDS ${name} "${out}/${stress}.bin")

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
            "${CMAKE_CURRENT_LIST_DIR}/check_tbt_${check}.py"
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
    "${CMAKE_CURRENT_LIST_DIR}/tbt_host/ownership.c"
    "${ui}/foreground.c"
)
target_link_libraries(tbt-ownership-test PRIVATE button-stream-native)
target_compile_definitions(tbt-ownership-test PRIVATE TBT_LAUNCHER)
target_include_directories(
    tbt-ownership-test
    PRIVATE
        "${CMAKE_CURRENT_LIST_DIR}/tbt_host"
        "${ui}"
        "${CMAKE_CURRENT_SOURCE_DIR}"
        "${PROJECT_SOURCE_DIR}/firmware/examples/arty-game-boot"
        "${PROJECT_SOURCE_DIR}/src/doom-stream"
)
set_target_properties(tbt-ownership-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${out}")
add_test(NAME doom.tbt.ownership COMMAND tbt-ownership-test)

# Share native Doom with the level tests. Only the input adapter is TBT-specific.
add_executable(
    tbt-home-test
    EXCLUDE_FROM_ALL
    "${CMAKE_CURRENT_LIST_DIR}/tbt_host/play.c"
    "${ui}/foreground.c"
    console_home.c
    console_buttons.c
    console_game.c
)
target_link_libraries(tbt-home-test PRIVATE doom-console-native button-stream-native)
target_compile_definitions(
    tbt-home-test
    PRIVATE TBT_LAUNCHER TBT_DASHBOARD malloc=sample_alloc free=sample_free
)
target_include_directories(
    tbt-home-test
    PRIVATE
        "${CMAKE_CURRENT_LIST_DIR}/tbt_host"
        "${ui}"
        "${PROJECT_SOURCE_DIR}/tests/software"
        "${PROJECT_SOURCE_DIR}/firmware/examples/arty-game-boot"
)
set_target_properties(tbt-home-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${out}")
add_dependencies(tbt-home-test doomgeneric-wad)
add_test(NAME doom.tbt.home COMMAND tbt-home-test "${doomgeneric_wad}")
set_tests_properties(doom.tbt.home doom.tbt.ownership PROPERTIES LABELS "doom;guest-ci" TIMEOUT 60)

if(NOT DOOM_CPU_TBT_UI STREQUAL "CLASSIC")
    add_executable(
        tbt-power-test
        EXCLUDE_FROM_ALL
        "${CMAKE_CURRENT_LIST_DIR}/tbt_host/instruments.c"
        "${ui}/telemetry.c"
        "${ui}/meter.c"
        "${ui}/power.c"
        "${ui}/monitor.c"
        "${mark}"
    )
    target_include_directories(
        tbt-power-test
        PRIVATE
            "${ui}"
            "${root}"
            "${meter_dir}"
            "${CMAKE_CURRENT_LIST_DIR}/tbt_host"
            "${CMAKE_CURRENT_LIST_DIR}/tbt_host/os"
            "${PROJECT_SOURCE_DIR}/firmware/nuttx/boards/common"
            "${PROJECT_SOURCE_DIR}/firmware/examples/arty-game-boot"
    )
    target_compile_definitions(tbt-power-test PRIVATE ${facts})
    set_target_properties(tbt-power-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${out}")
    add_test(NAME doom.tbt.power COMMAND tbt-power-test)
    set_tests_properties(doom.tbt.power PROPERTIES LABELS "doom;guest-ci" TIMEOUT 60)
endif()

# Local only. Serial NOR reads for the normal and two damaged slots add
# three full offline boots. Hosted Home runs the same menu from DDR.
if(TARGET arty-tbt-slot)
    nuttx_game_check(
        check-nuttx-tbt-cold-rtl
        nuttx-rtl
        2400
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${CMAKE_CURRENT_LIST_DIR}/check_tbt_cold.py"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
            "${PROJECT_BINARY_DIR}/targets"
            "${cold}/slot.bin"
            "$<TARGET_FILE:tbt-preview>"
        DEPENDS arty-tbt-slot tbt-preview arty-flash-stream-tft-sim arty-flash-rom
    )
endif()
