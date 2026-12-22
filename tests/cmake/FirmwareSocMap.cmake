cmake_minimum_required(VERSION 3.28)

foreach(image IN ITEMS hello-world-c spi-dma-rom)
    file(STRINGS "${TARGETS}/${image}/soc.inc" asm_defines REGEX "^[.]equ ")
    file(STRINGS "${TARGETS}/${image}/soc.h" c_defines REGEX "^#define [A-Z0-9_]+ ")
    list(TRANSFORM asm_defines REPLACE "^[.]equ ([A-Z0-9_]+), (.+)$" "\\1=\\2")
    list(TRANSFORM c_defines REPLACE "^#define ([A-Z0-9_]+) [(](.+)[)]$" "\\1=\\2")
    if(
        NOT asm_defines STREQUAL c_defines
        OR NOT "STACK_TOP=SRAM0_BASE + SRAM0_SIZE" IN_LIST c_defines
        OR NOT "SRAM0_BASE=268435456" IN_LIST c_defines
        OR NOT "UART0_BASE=1073741824" IN_LIST c_defines
    )
        message(
            FATAL_ERROR
            "SoC map mismatch for ${image}\nAssembly: ${asm_defines}\nC: ${c_defines}"
        )
    endif()
    if(image STREQUAL "hello-world-c")
        if(NOT "SRAM0_SIZE=16384" IN_LIST c_defines OR "DMA0_BASE=1073741856" IN_LIST c_defines)
            message(FATAL_ERROR "Unexpected base-profile SoC map: ${c_defines}")
        endif()
    elseif(
        NOT "SRAM0_SIZE=524288" IN_LIST c_defines
        OR NOT "DMA0_BASE=1073741856" IN_LIST c_defines
    )
        message(FATAL_ERROR "Unexpected Doom-profile SoC map: ${c_defines}")
    endif()
endforeach()
