set(stack_profile rd32i-base)
doom_cpu_add_firmware_image(
    arty-reset-guest
    PROFILE rd32imd-demo1-lcd
    STARTUP CRT0
    OPTIMIZATION Oz
    SOURCES arty_reset.c
)
doom_cpu_add_firmware_image(
    stack-rom
    PROFILE ${stack_profile}
    IMAGE stack
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES stack/stack.S
    TEST_CASE boot_ok.stack
)
get_property(sram_bytes GLOBAL PROPERTY "DOOM_CPU_SOC.${stack_profile}.STACK_SIZE")
add_test(
    NAME firmware.stack-reservation
    COMMAND
        "${CMAKE_COMMAND}" "-DMC=${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-mc"
        "-DLLD=${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/lld"
        "-DSCRIPT=${PROJECT_SOURCE_DIR}/firmware/runtime/rom.ld"
        "-DMAP_DIR=${PROJECT_BINARY_DIR}/targets/stack-rom"
        "-DWORK=${PROJECT_BINARY_DIR}/targets/stack-rom/boundary" "-DSRAM_BYTES=${sram_bytes}" -P
        "${CMAKE_CURRENT_LIST_DIR}/check_stack.cmake"
)
set_tests_properties(firmware.stack-reservation PROPERTIES LABELS firmware-link)
add_dependencies(firmware-test-inputs stack-rom llvm-mc lld)

doom_cpu_add_firmware_image(
    unmapped-access-rom
    PROFILE rd32i-base
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES unmapped_access.S
    ASM_INCLUDES report_ok.inc
    TEST_CASE firmware.unmapped-access
)

doom_cpu_add_firmware_image(
    globals-rom
    PROFILE rd32i-base
    IMAGE globals
    STARTUP CRT0
    CONSOLE UART_TX
    SOURCES globals/main.S
    TEST_CASE boot_ok.globals
)

doom_cpu_add_firmware_image(
    libc-strlen-rom
    PROFILE rd32i-base
    IMAGE libc_strlen
    STARTUP CRT0
    CONSOLE UART_TX
    SOURCES libc_strlen/main.S libc_strlen/measure.c
    LIBRARIES libc
    C_HEADERS string.h
    C_OPTIONS -fno-builtin-strlen
    ASM_INCLUDES report_ok.inc
    TEST_CASE boot_ok.libc_strlen
)

doom_cpu_add_firmware_image(
    printf-formats-rom
    PROFILE rd32i-base
    IMAGE printf-formats
    STARTUP CRT0
    CONSOLE UART_STDIO
    SOURCES printf_formats.c
    LIBRARIES libc builtins
    C_HEADERS stdio.h
    C_OPTIONS -fno-builtin-printf
    TEST_CASE boot_ok.printf-formats
    EXPECTED_LINE "-7 RD32I 123456789abcdef0 A 4294967297 %"
)

doom_cpu_add_firmware_image(
    libc-alloc-rom
    PROFILE rd32i-base
    STARTUP CRT0
    CONSOLE UART_STDIO
    SOURCES libc_alloc.c
    LIBRARIES libc builtins
    C_HEADERS stdio.h stdlib.h
    C_OPTIONS -fno-builtin-malloc -fno-builtin-realloc -fno-builtin-free
    TEST_CASE firmware.libc-alloc
    EXPECTED_LINE "Allocator OK"
)

if(TARGET rd32i-doomgeneric)
    doom_cpu_add_firmware_image(
        doom-file-errors-rom
        PROFILE rd32i-base
        STARTUP CRT0
        CONSOLE UART_STDIO
        SOURCES doom_file_errors.c
        LIBRARIES doomgeneric libc builtins
        C_HEADERS stdio.h
        C_OPTIONS -fno-builtin
        TEST_CASE firmware.doom-file-errors
        EXPECTED_LINE "File errors OK"
    )
endif()

doom_cpu_add_firmware_image(
    arty-console-preload
    PROFILE rd32imd-arty-boot
    STARTUP OWN
    SOURCES arty_console_preload.S
)
doom_cpu_add_firmware_image(
    arty-map
    PROFILE rd32imd-arty-boot
    STARTUP OWN
    SOURCES arty_map.S
    ASM_INCLUDES access_fault.inc
)

block()
    set(profiles test-tp0 rd32imd-tp1-chip)
    set(devices tp0 tp1)
    foreach(device profile IN ZIP_LISTS devices profiles)
        doom_cpu_add_firmware_image(
            ${device}-fault-rom
            PROFILE ${profile}
            STARTUP OWN
            CONSOLE UART_TX
            SOURCES texel_faults.S
            ASM_INCLUDES access_fault.inc report_ok.inc
            TEST_CASE firmware.${device}-fault
        )
        set_property(TEST rtl.firmware.${device}-fault APPEND PROPERTY LABELS arty-ci)
    endforeach()
endblock()

doom_cpu_add_firmware_image(
    arty-game-data
    PROFILE rd32imd-arty-boot
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES arty_data.S
    ASM_INCLUDES report_ok.inc
)
doom_cpu_add_firmware_image(
    arty-console-meter
    PROFILE rd32imd-console
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES arty_console_meter.S
    ASM_INCLUDES
        access_fault.inc
        report_ok.inc
        "${PROJECT_BINARY_DIR}/targets/power-meter/meter_regs.inc"
)
foreach(device IN ITEMS timer inputs)
    doom_cpu_add_firmware_image(
        arty-console-${device}
        PROFILE rd32imd-console
        STARTUP OWN
        CONSOLE UART_TX
        SOURCES arty_console_${device}.S
        ASM_INCLUDES access_fault.inc report_ok.inc
    )
endforeach()

doom_cpu_add_firmware_image(
    arty-console-switch
    PROFILE rd32imd-console
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES arty_console_switch.S
    ASM_INCLUDES report_ok.inc
)
doom_cpu_add_firmware_image(
    arty-console-uart
    PROFILE rd32imd-console
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES arty_console_uart.S
    ASM_INCLUDES report_ok.inc
)
doom_cpu_add_firmware_image(
    arty-console-batch
    PROFILE rd32imd-console
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES arty_console_batch.S
    ASM_INCLUDES report_ok.inc
)
foreach(device IN ITEMS dialog pins ddr)
    doom_cpu_add_firmware_image(
        arty-console-${device}
        PROFILE rd32imd-console
        STARTUP OWN
        CONSOLE UART_TX
        SOURCES arty_console_${device}.S
        ASM_INCLUDES report_ok.inc
    )
endforeach()
doom_cpu_add_firmware_image(
    arty-console-frame
    PROFILE rd32imd-console
    STARTUP CRT0
    SOURCES arty_console_frame.c
    C_OPTIONS
        "-I${PROJECT_SOURCE_DIR}/firmware/platforms/tp1"
        "-I${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}"
)
doom_cpu_add_firmware_image(
    arty-console-load
    PROFILE rd32imd-console-lcd
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES arty_console_load.S
    ASM_INCLUDES report_ok.inc
)

function(add_arty_memory_test name)
    doom_cpu_add_firmware_image(
        ${name}-rom
        PROFILE rd32imd-base
        STARTUP CRT0
        CONSOLE UART_STDIO
        SOURCES
            arty_game_memory.c
            "${PROJECT_SOURCE_DIR}/firmware/examples/doomgeneric/arty_memory.c"
        LIBRARIES libc builtins
        C_HEADERS stdio.h string.h
        C_OPTIONS -fno-builtin-memcpy -fno-builtin-memset ${ARGN}
        TEST_CASE firmware.${name}
        EXPECTED_LINE "Memory OK"
    )
endfunction()
add_arty_memory_test(arty-game-memory -DARTY_DEMO1=1)
add_arty_memory_test(arty-e1m1-memory)

doom_cpu_add_firmware_image(
    llvm-add-rom
    PROFILE rd32i-base
    IMAGE llvm_add
    STARTUP CRT0
    CONSOLE UART_TX
    SOURCES llvm_add/main.S llvm_add/add.ll
    ASM_INCLUDES report_ok.inc
    TEST_CASE boot_ok.llvm_add
)

foreach(opt IN ITEMS O0 O2)
    foreach(core IN ITEMS rd32i rd32im rd32imd)
        set(image integer-arithmetic-${opt})
        if(NOT core STREQUAL "rd32i")
            string(APPEND image "-${core}")
        endif()
        doom_cpu_add_firmware_image(
            ${image}-rom
            PROFILE ${core}-base
            IMAGE ${image}
            STARTUP CRT0
            SOURCES integer_arithmetic.c
            LIBRARIES libc builtins
            CONSOLE UART_STDIO
            OPTIMIZATION ${opt}
            C_OPTIONS -fno-builtin-strlen
            C_HEADERS string.h
            TEST_CASE firmware.${image}
            EXPECTED_LINE "Integer arithmetic OK"
        )
    endforeach()

    doom_cpu_add_firmware_image(
        varargs-${opt}-rom
        PROFILE rd32i-base
        IMAGE varargs_${opt}
        STARTUP CRT0
        CONSOLE UART_TX
        OPTIMIZATION ${opt}
        SOURCES varargs/start.S varargs/caller.c varargs/callee.c
        ASM_INCLUDES report_ok.inc
        TEST_CASE boot_ok.varargs_${opt}
    )

    doom_cpu_add_firmware_image(
        soft-float-abi-${opt}-rom
        PROFILE rd32i-base
        STARTUP CRT0
        CONSOLE UART_TX
        OPTIMIZATION ${opt}
        SOURCES soft_float/main.S soft_float/calls.c
        ASM_INCLUDES report_ok.inc
        TEST_CASE firmware.soft-float-abi-${opt}
    )

    doom_cpu_add_firmware_image(
        llvm-calls-${opt}-rom
        PROFILE rd32i-base
        IMAGE llvm_calls_${opt}
        STARTUP CRT0
        CONSOLE UART_TX
        OPTIMIZATION ${opt}
        SOURCES llvm_calls/main.S llvm_calls/add_twice.ll llvm_add/add.ll
        ASM_INCLUDES report_ok.inc
        TEST_CASE boot_ok.llvm_calls_${opt}
    )

    set(sum_source_ir sram_sum/sum.ll)
    set(sum_source_c sram_sum/sum.c)
    foreach(lang IN ITEMS ir c)
        doom_cpu_add_firmware_image(
            sram-sum-${lang}-${opt}-rom
            PROFILE rd32i-base
            IMAGE sram_sum_${lang}_${opt}
            STARTUP CRT0
            CONSOLE UART_TX
            OPTIMIZATION ${opt}
            SOURCES sram_sum/main.S "${sum_source_${lang}}"
            ASM_INCLUDES report_ok.inc
            TEST_CASE boot_ok.sram_sum_${lang}_${opt}
        )
    endforeach()
endforeach()

doom_cpu_add_firmware_image(
    d-tier1-rom
    PROFILE rd32imd-base
    STARTUP CRT0
    CONSOLE UART_STDIO
    SOURCES d_tier1.c
    LIBRARIES libc builtins
    C_HEADERS stdio.h
    TEST_CASE firmware.d-tier1
    EXPECTED_LINE "D Tier 1 OK"
)

doom_cpu_add_firmware_image(
    texel-pipeline-rom
    PROFILE test-tp0
    STARTUP CRT0
    CONSOLE UART_STDIO
    SOURCES texel_pipeline.c
    LIBRARIES libc builtins
    C_HEADERS stdio.h
    TEST_CASE firmware.texel-pipeline
    EXPECTED_LINE "Texel 856edb44 STATUS 000 100 100 000 map 1a"
)

doom_cpu_add_firmware_image(spi-dma-rom PROFILE rd32im-doom STARTUP OWN SOURCES spi_dma/transfer.S)
doom_cpu_add_firmware_image(
    dma-interrupt-rom
    PROFILE rd32im-doom
    STARTUP OWN
    CONSOLE UART_TX
    SOURCES spi_dma/interrupt.S
    ASM_INCLUDES report_ok.inc
    TEST_CASE firmware.dma-interrupt
)
doom_cpu_add_firmware_image(
    serial-contention-rom
    PROFILE rd32im-doom
    STARTUP OWN
    SOURCES spi_dma/contention.S
    TEST_CASE firmware.serial-contention
    EXPECTED_LINE "ABDC"
)
get_target_property(dma_sim rd32im-doom-sim DOOM_CPU_RUNNER_EXECUTABLE)
cmake_path(GET dma_sim PARENT_PATH dma_sim_dir)
set(dma_rom "${PROJECT_BINARY_DIR}/targets/spi-dma-rom/spi-dma-rom.bin")
add_test(
    NAME firmware.dma-uart
    COMMAND "${dma_sim}" --cycles 16000000 --stop-on-line DMA --expect "DMA\n" "${dma_rom}"
)
add_test(NAME firmware.dma-spi COMMAND "${dma_sim_dir}/spi_dma_pins" "${dma_rom}")
set_tests_properties(firmware.dma-uart firmware.dma-spi PROPERTIES LABELS rtl-firmware TIMEOUT 90)
add_dependencies(rtl-firmware-test-inputs rd32im-doom-sim spi-dma-rom)

# transfer.S fills RAM with (0x53 + 37*i) mod 256, sends RGB565 via SPI DMA,
# then sends the line "DMA" through UART DMA after the LCD releases CS.
add_test(
    NAME firmware.dma-lcd
    COMMAND
        "${CMAKE_COMMAND}" "-DSIM=$<TARGET_FILE:rd32-interpreter>" "-DROM=${dma_rom}"
        "-DSTOP_LINE=DMA" "-DARGS=--profile;rd32im-doom;--frame-out"
        "-DFRAME=${PROJECT_BINARY_DIR}/targets/rd32-interpreter/dma.ppm"
        "-DSHA256=e05c4ace1b152fdc370284d62efa3c7526ec1b4bd135a21acabb56deb8e3bf97" -P
        "${CMAKE_CURRENT_LIST_DIR}/check_lcd_frame.cmake"
)
set_tests_properties(firmware.dma-lcd PROPERTIES LABELS "firmware;interpreter" TIMEOUT 30)
add_dependencies(firmware-test-inputs spi-dma-rom)
