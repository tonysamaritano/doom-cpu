doom_cpu_add_firmware_image(
    boot-ok-rom
    PROFILE rd32i-base
    IMAGE boot
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES examples/boot_ok/boot.S
    TEST_CASE boot_ok.uart
    EXPECTED_SHA256 4cdab38caf733ff74367d3e15be301bbe983f6df1a2c4ebf8f0529ff4f5af974
)

doom_cpu_add_firmware_image(
    uart-echo
    PROFILE rd32i-base
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES examples/uart-echo/main.S
    ASM_INCLUDES examples/uart-echo/console.inc
    TEST_CASE firmware.uart-echo
    EXPECTED_LINE "OK"
)

doom_cpu_add_firmware_image(
    uart-echo-rd32imd
    PROFILE rd32imd-arty
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES examples/uart-echo/rd32imd.S
    ASM_INCLUDES examples/uart-echo/console.inc
)

doom_cpu_add_firmware_image(
    arty-pixels
    PROFILE rd32imd-arty
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES examples/arty-pixels/main.S
)

doom_cpu_add_firmware_image(
    arty-game-boot
    PROFILE rd32imd-arty-boot
    STARTUP CRT0
    OPTIMIZATION Oz
    SOURCES examples/arty-game-boot/main.c
)
doom_cpu_add_firmware_image(
    arty-flash-boot
    PROFILE rd32imd-flash-boot
    STARTUP CRT0
    OPTIMIZATION Oz
    SOURCES examples/arty-game-boot/main.c
)
doom_cpu_add_firmware_image(
    arty-flash-net-boot
    PROFILE rd32imd-flash-net-boot
    STARTUP CRT0
    OPTIMIZATION Oz
    SOURCES examples/arty-game-boot/main.c
)
doom_cpu_add_firmware_image(
    arty-game-smoke
    PROFILE rd32imd-e1m1
    STARTUP CRT0
    OPTIMIZATION Oz
    SOURCES examples/arty-game-boot/smoke.c
)
doom_cpu_add_firmware_image(
    arty-lcd-bars
    PROFILE rd32imd-demo1-lcd
    STARTUP CRT0
    OPTIMIZATION Oz
    SOURCES examples/arty-game-boot/lcd_bars.c
)

doom_cpu_add_firmware_image(
    arty-tp1
    PROFILE rd32imd-arty-tp1
    STARTUP CRT0
    OPTIMIZATION Oz
    SOURCES examples/arty-tp1/main.c
    C_OPTIONS "-I${CMAKE_CURRENT_LIST_DIR}/platforms/tp1" "-I${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}"
)

doom_cpu_add_firmware_image(
    hello-world-c
    PROFILE rd32i-base
    STARTUP CRT0
    CONSOLE UART_STDIO
    SOURCES examples/hello-world-c/main.c
    LIBRARIES libc builtins
    C_HEADERS stdio.h
    C_OPTIONS -fno-builtin-printf
    TEST_CASE boot_ok.hello-world-c
    EXPECTED_LINE "Hello, world!"
)

set(wall_expected "Wall POC checksum: 3d73ec9c")
function(add_wall_example target profile)
    get_property(core GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.CORE")
    if(NOT TARGET ${core}-doom-poc)
        doom_cpu_add_firmware_library(doom-poc ${core})
    endif()
    get_property(runner GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.RUNNER")
    doom_cpu_add_firmware_image(
        ${target}
        PROFILE ${profile}
        STARTUP CRT0
        CONSOLE UART_STDIO
        SOURCES examples/wall-poc/main.c
        LIBRARIES doom-poc libc builtins
        C_HEADERS stdio.h
        C_OPTIONS -fno-builtin-printf
        TEST_CASE firmware.${target}
        EXPECTED_LINE "${wall_expected}"
    )

    get_target_property(simulator ${runner} DOOM_CPU_RUNNER_EXECUTABLE)
    set(wall_benchmark_command
        "${CMAKE_COMMAND}"
        "-DREADOBJ=${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-readobj"
        "-DIMAGE=${PROJECT_BINARY_DIR}/targets/${target}/${target}"
        "-DSIM=${simulator}"
        "-DEXPECTED_LINE=${wall_expected}"
        -P
        "${CMAKE_CURRENT_LIST_DIR}/examples/wall-poc/benchmark.cmake"
    )
    add_custom_target(benchmark-${target} COMMAND ${wall_benchmark_command} VERBATIM)
    add_dependencies(benchmark-${target} ${runner} ${target} llvm-readobj)
    if(BUILD_TESTING)
        add_test(NAME firmware.${target}-timing COMMAND ${wall_benchmark_command})
        set_tests_properties(firmware.${target}-timing PROPERTIES LABELS rtl-firmware)
        add_dependencies(rtl-firmware-test-inputs llvm-readobj)
    endif()
endfunction()
add_wall_example(wall-poc rd32i-base)
add_wall_example(wall-poc-rd32im rd32im-base)
