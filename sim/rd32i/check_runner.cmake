cmake_minimum_required(VERSION 3.28)

file(MAKE_DIRECTORY "${TEST_DIR}")
set(rom "${TEST_DIR}/rom.bin")
set(options --cycles 100)
set(expected_status 0)
set(expected_bytes "")
set(expected_diagnostic "100 clocks \\| 0 UART bytes received")
if(CASE STREQUAL "missing")
    file(REMOVE "${rom}")
    set(expected_status 1)
    set(expected_diagnostic "Cannot read ROM image")
elseif(CASE STREQUAL "empty")
    file(WRITE "${rom}" "")
    set(expected_status 1)
    set(expected_diagnostic "ROM image is empty")
elseif(CASE STREQUAL "framebuffer" OR CASE STREQUAL "framebuffer_unwritable")
    set(assembler "${LLVM_BIN_DIR}/llvm-mc")
    set(objcopy "${LLVM_BIN_DIR}/llvm-objcopy")
    if(NOT EXISTS "${assembler}" OR NOT EXISTS "${objcopy}")
        message(FATAL_ERROR "Build the check-rtl-firmware target to provision the RD32I tools.")
    endif()
    set(object "${TEST_DIR}/framebuffer.o")
    execute_process(
        COMMAND
            "${assembler}" --triple=rd32i --filetype=obj
            "${CMAKE_CURRENT_LIST_DIR}/framebuffer_fixture.S" -o "${object}"
        COMMAND_ERROR_IS_FATAL ANY
    )
    execute_process(
        COMMAND "${objcopy}" --only-section=.text -O binary "${object}" "${rom}"
        COMMAND_ERROR_IS_FATAL ANY
    )
    set(expected_bytes "R!\nR\n")
    if(CASE STREQUAL "framebuffer_unwritable")
        set(image "${TEST_DIR}/directory")
        file(MAKE_DIRECTORY "${image}")
        set(expected_status 1)
        set(expected_diagnostic "Cannot write framebuffer image")
    else()
        set(image "${TEST_DIR}/frame.ppm")
        file(REMOVE "${image}")
        set(expected_diagnostic "clocks \\| 5 UART bytes received")
    endif()
    set(options
        --cycles
        2000
        --stop-on-line
        R
        --framebuffer
        0x10000002
        2
        2
        6
        rgb565
        --framebuffer-out
        "${image}"
    )
else()
    # Nontrapping idle ROM: jal r0, 0 (0x0000000f, little endian).
    execute_process(
        COMMAND printf "\\017\\000\\000\\000"
        OUTPUT_FILE "${rom}"
        COMMAND_ERROR_IS_FATAL ANY
    )
    if(CASE STREQUAL "at_limit" OR CASE STREQUAL "over_limit")
        math(EXPR padding "${ROM_SIZE} - 4")
        string(REPEAT "x" ${padding} data)
        file(APPEND "${rom}" "${data}")
        if(CASE STREQUAL "over_limit")
            file(APPEND "${rom}" "x")
            set(expected_status 1)
            set(expected_diagnostic "ROM image exceeds the ${ROM_SIZE}-byte profile limit")
        endif()
    elseif(CASE STREQUAL "measure")
        # Two sequential addi r0, r0, 0 instructions followed by the idle jump.
        execute_process(
            COMMAND printf "\\003\\000\\000\\000\\003\\000\\000\\000\\017\\000\\000\\000"
            OUTPUT_FILE "${rom}"
            COMMAND_ERROR_IS_FATAL ANY
        )
        list(APPEND options --measure 0 8)
        set(expected_diagnostic "2 cycles, 2 retired instructions")
    elseif(CASE STREQUAL "measure_incomplete")
        list(APPEND options --measure 0 8)
        set(expected_status 2)
        set(expected_diagnostic "Measurement interval did not complete")
    elseif(CASE STREQUAL "timeout")
        list(APPEND options --expect "OK\n")
        set(expected_status 2)
        set(expected_diagnostic "UART expectation timed out after 100 clocks")
    elseif(CASE STREQUAL "stop_line_timeout")
        list(APPEND options --stop-on-line "OK")
        set(expected_status 2)
        set(expected_diagnostic "UART stop line not received after 100 clocks")
    elseif(CASE STREQUAL "framebuffer_bounds")
        list(
            APPEND options
            --framebuffer
            0x10003ffe
            1
            2
            2
            rgb565
            --framebuffer-out
            "${TEST_DIR}/frame.ppm"
        )
        set(expected_status 1)
        set(expected_diagnostic
            "Framebuffer dimensions, byte stride, or address exceed the SRAM region"
        )
    elseif(CASE STREQUAL "spi_lcd_no_frame" OR CASE STREQUAL "spi_lcd_conflicting_sources")
        set(image "${TEST_DIR}/frame.ppm")
        file(REMOVE "${image}")
        list(APPEND options --spi-lcd --framebuffer-out "${image}")
        set(expected_status 1)
        set(expected_diagnostic "SPI LCD frame incomplete")
        if(CASE STREQUAL "spi_lcd_conflicting_sources")
            list(
                APPEND options
                --framebuffer
                0x10000000
                1
                1
                2
                rgb565
            )
            set(expected_diagnostic "Usage: rd32i_sim")
        endif()
    endif()
endif()

execute_process(
    COMMAND "${SIM}" ${options} "${rom}"
    RESULT_VARIABLE status
    OUTPUT_VARIABLE bytes
    ERROR_VARIABLE diagnostic
    TIMEOUT 10
)
if(
    NOT status STREQUAL expected_status
    OR NOT bytes STREQUAL expected_bytes
    OR NOT diagnostic MATCHES "${expected_diagnostic}"
)
    message(FATAL_ERROR "Runner returned ${status}, UART output [${bytes}], stderr [${diagnostic}]")
endif()

if(CASE STREQUAL "framebuffer")
    file(READ "${image}" pixels HEX)
    if(NOT pixels STREQUAL "50360a3220320a3235350aff000000ff000000ffffffff")
        message(FATAL_ERROR "Unexpected 2x2 red/green/blue/white PPM bytes: ${pixels}")
    endif()
elseif(
    (CASE STREQUAL "spi_lcd_no_frame" OR CASE STREQUAL "spi_lcd_conflicting_sources")
    AND EXISTS "${image}"
)
    message(FATAL_ERROR "Failed LCD capture wrote ${image}")
endif()
