list(TRANSFORM objects REPLACE ".*/" "" OUTPUT_VARIABLE archive_members)
add_test(NAME doom.engine.rd32im-objects
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_LIST_DIR}/check_doom_objects.py"
        --archive "${archive}" --llvm-bin "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin" --members ${archive_members})
add_test(NAME doom.engine.source-recovery
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_doom_prepare.py"
        "${CMAKE_CURRENT_SOURCE_DIR}/prepare.py" "${upstream}" "${output}")
set_tests_properties(doom.engine.rd32im-objects doom.engine.source-recovery PROPERTIES LABELS doom)
set(doom_engine_test_inputs doom-rd32im-compile lld llvm-readobj llvm-objdump)
add_custom_target(check-doom-rd32im
    COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -R "^doom[.]engine[.]"
    DEPENDS ${doom_engine_test_inputs} VERBATIM)

doom_cpu_add_firmware_image(doom-bind-rom
    PROFILE rd32im-doom STARTUP CRT0 CONSOLE UART_STDIO OPTIMIZATION Oz
    SOURCES "${CMAKE_CURRENT_LIST_DIR}/doom_bind.c"
    LIBRARIES doom-tiny libc builtins C_HEADERS stdio.h
    C_OPTIONS -ffunction-sections -fdata-sections
    ${game_link_args})
add_test(NAME doom.e1m1.bind COMMAND "${game_sim}" --cycles 4000000
    --expect "Doom bindings OK\n" "${PROJECT_BINARY_DIR}/targets/doom-bind-rom/doom-bind-rom.bin")
add_test(NAME doom.e1m1.layout COMMAND "${CMAKE_COMMAND}"
    "-DMC=${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-mc" "-DLLD=${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/lld"
    "-DSCRIPT=${game_linker}" "-DMAP_DIR=${game_dir}" "-DWORK=${game_dir}/layout"
    "-DFRAMEBUFFER=${game_framebuffer}" -P "${CMAKE_CURRENT_LIST_DIR}/check_doom_layout.cmake")
add_test(NAME doom.e1m1.frame COMMAND "${CMAKE_COMMAND}"
    "-DSIM=${game_sim}" "-DROM=${game_image}" "-DFRAME=${game_dir}/e1m1.ppm"
    "-DFRAMEBUFFER=${game_framebuffer}" "-DDISPLAY_ARGS=${game_display_args}" -P "${CMAKE_CURRENT_LIST_DIR}/check_e1m1.cmake")
set_tests_properties(doom.e1m1.bind PROPERTIES LABELS doom TIMEOUT 10)
set_tests_properties(doom.e1m1.layout PROPERTIES LABELS doom)
set_tests_properties(doom.e1m1.frame PROPERTIES LABELS doom TIMEOUT 240)
set(doom_e1m1_test_inputs doom-e1m1 doom-bind-rom ${game_runner} llvm-mc lld)
add_custom_target(check-doom-e1m1
    COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -R "^doom[.]e1m1[.]"
    DEPENDS ${doom_e1m1_test_inputs} USES_TERMINAL VERBATIM)

set(demo_dir "${PROJECT_BINARY_DIR}/targets/doom-demo")
set(demo_expectation "-DROM=${demo_dir}/doom-demo.bin" "-DSTOP_LINE=DEMO1 FRAME 8"
    "-DSHA256=3b5113406d1cd0248fa58cc5250fd53c32f8f7355e650ffa0ad80441a3ca9577")
add_test(NAME doom.demo.playback COMMAND "${CMAKE_COMMAND}"
    "-DSIM=${game_sim}" ${demo_expectation} "-DFRAME=${demo_dir}/frame8.ppm"
    "-DARGS=--cycles;200000000;--spi-lcd;--framebuffer-out" -P "${CMAKE_CURRENT_LIST_DIR}/check_lcd_frame.cmake")
set_tests_properties(doom.demo.playback PROPERTIES LABELS doom TIMEOUT 240)
set(doom_demo_test_inputs doom-demo ${game_runner} rd32-interpreter)
add_custom_target(check-doom-demo
    COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -R "^(interpreter[.])?doom[.]demo[.]"
    DEPENDS ${doom_demo_test_inputs} USES_TERMINAL VERBATIM)

add_custom_target(doom-test-inputs
    DEPENDS ${doom_engine_test_inputs} ${doom_e1m1_test_inputs} ${doom_demo_test_inputs}
        ${doom_index_test_inputs})

# Frame 8 takes about 46M steps with the DMA interrupt and 75M with polling.
add_test(NAME interpreter.doom.demo.playback COMMAND "${CMAKE_COMMAND}"
    "-DSIM=$<TARGET_FILE:rd32-interpreter>" ${demo_expectation}
    "-DFRAME=${PROJECT_BINARY_DIR}/targets/rd32-interpreter/frame8.ppm"
    "-DARGS=--profile;rd32im-doom;--max-steps;55000000;--frame-out" -P "${CMAKE_CURRENT_LIST_DIR}/check_lcd_frame.cmake")
set_tests_properties(interpreter.doom.demo.playback PROPERTIES LABELS interpreter TIMEOUT 240)
