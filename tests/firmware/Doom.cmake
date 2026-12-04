list(TRANSFORM objects REPLACE ".*/" "" OUTPUT_VARIABLE archive_members)
add_test(NAME doom.engine.rd32im-objects
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_LIST_DIR}/check_doom_objects.py"
        --archive "${archive}" --llvm-bin "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin" --members ${archive_members})
add_custom_target(check-doom-rd32im
    COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -R "^doom[.]engine[.]rd32im-objects$"
    DEPENDS doom-rd32im-compile lld llvm-readobj llvm-objdump VERBATIM)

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
add_custom_target(check-doom-e1m1
    COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -R "^doom[.]e1m1[.]"
    DEPENDS doom-e1m1 doom-bind-rom ${game_runner} USES_TERMINAL VERBATIM)
