cmake_minimum_required(VERSION 3.28)
if(NOT EXISTS "${MC}" OR NOT EXISTS "${LLD}" OR NOT EXISTS "${MAP_DIR}/memory.ld")
    message(FATAL_ERROR "Build check-doom-e1m1 to provision the tools and memory map.")
endif()

file(STRINGS "${MAP_DIR}/memory.ld" sram REGEX "SRAM .*ORIGIN")
if(NOT sram MATCHES "ORIGIN = ([0-9]+),")
    message(FATAL_ERROR "No SRAM origin in ${MAP_DIR}/memory.ld")
endif()
set(sram_base "${CMAKE_MATCH_1}")
file(MAKE_DIRECTORY "${WORK}")

# The short-pointer NULL slot, zone and video planes precede the libc heap.
# Leave exactly 8 KiB for the heap and 16 KiB for the stack, then cross that
# boundary by one byte of static storage.
foreach(extra IN ITEMS 0 1)
    math(EXPR bss_bytes "${FRAMEBUFFER} - ${sram_base} - (160 + 8 + 16) * 1024 - 2 * 320 * 168 - 4 + ${extra}")
    file(WRITE "${WORK}/boundary.S" "
    .section .text.start,\"ax\",@progbits
    .globl _start
_start:
    ret
    .bss
    .space ${bss_bytes}
    .section .doom_whx,\"a\",@progbits
    .space 36
    .section .doom_planes,\"aw\",@nobits
    .space 2 * 320 * 168
    .section .doom_framebuffer,\"aw\",@nobits
    .space 320 * 200 * 2
")
    execute_process(COMMAND "${MC}" --triple=rd32i --filetype=obj
        "${WORK}/boundary.S" -o "${WORK}/boundary.o" COMMAND_ERROR_IS_FATAL ANY)
    execute_process(COMMAND "${LLD}" -flavor gnu
        -L "${MAP_DIR}" -T "${SCRIPT}" "--defsym=__doom_framebuffer_base=${FRAMEBUFFER}"
        "${WORK}/boundary.o" -o "${WORK}/boundary.elf"
        RESULT_VARIABLE status ERROR_VARIABLE diagnostic)
    if((extra EQUAL 0 AND NOT status EQUAL 0) OR
       (extra EQUAL 1 AND (status EQUAL 0 OR NOT diagnostic MATCHES "Doom static RAM overlaps")))
        message(FATAL_ERROR "Unexpected Doom memory boundary result for ${bss_bytes} static bytes: ${status} ${diagnostic}")
    endif()
endforeach()
