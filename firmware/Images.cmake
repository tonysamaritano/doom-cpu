doom_cpu_add_firmware_image(boot-ok-rom
    PROFILE rd32i-base IMAGE boot STARTUP OWN CONSOLE UART_TX
    SOURCES examples/boot_ok/boot.S
    BOOT_COMPAT TEST_CASE boot_ok.uart
    EXPECTED_SHA256 4cdab38caf733ff74367d3e15be301bbe983f6df1a2c4ebf8f0529ff4f5af974
)

if(BUILD_TESTING)
    set(hello_boot_compat BOOT_COMPAT)
endif()
doom_cpu_add_firmware_image(hello-world-c
    PROFILE rd32i-base STARTUP CRT0 CONSOLE UART_STDIO
    SOURCES examples/hello-world-c/main.c
    LIBRARIES libc builtins C_HEADERS stdio.h C_OPTIONS -fno-builtin-printf
    ${hello_boot_compat} TEST_CASE boot_ok.hello-world-c EXPECTED_LINE "Hello, world!"
)
unset(hello_boot_compat)

set(wall_expected "Wall POC checksum: 3d73ec9c")
doom_cpu_add_firmware_image(wall-poc
    PROFILE rd32i-base STARTUP CRT0 CONSOLE UART_STDIO
    SOURCES examples/wall-poc/main.c
    LIBRARIES doom-poc libc builtins C_HEADERS stdio.h C_OPTIONS -fno-builtin-printf
    TEST_CASE firmware.wall-poc EXPECTED_LINE "${wall_expected}"
)

set(wall_benchmark_command "${CMAKE_COMMAND}"
    "-DREADOBJ=${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-readobj"
    "-DIMAGE=${PROJECT_BINARY_DIR}/targets/wall-poc/wall-poc"
    "-DSIM=${RD32I_SIM_EXECUTABLE}" "-DEXPECTED_LINE=${wall_expected}"
    -P "${CMAKE_CURRENT_LIST_DIR}/examples/wall-poc/benchmark.cmake")
add_custom_target(benchmark-wall-poc COMMAND ${wall_benchmark_command} VERBATIM)
add_dependencies(benchmark-wall-poc rd32i-sim wall-poc llvm-readobj)
if(BUILD_TESTING)
    add_test(NAME firmware.wall-poc-timing COMMAND ${wall_benchmark_command})
    set_tests_properties(firmware.wall-poc-timing PROPERTIES LABELS firmware)
    add_dependencies(check-firmware llvm-readobj)
endif()
