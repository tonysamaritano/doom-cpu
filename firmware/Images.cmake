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
