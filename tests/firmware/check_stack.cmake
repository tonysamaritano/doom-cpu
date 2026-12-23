cmake_minimum_required(VERSION 3.28)
if(NOT EXISTS "${MC}" OR NOT EXISTS "${LLD}")
    message(FATAL_ERROR "Build the check-firmware target to provision the RD32I tools.")
endif()
file(MAKE_DIRECTORY "${WORK}")
# Exercise the same default reserve as the normal application link.
set(stack_bytes 2048)
foreach(extra IN ITEMS 0 1)
    math(EXPR used "${SRAM_BYTES} - ${stack_bytes} + ${extra}")
    file(
        WRITE "${WORK}/boundary.s"
        ".section .text.start,\"ax\",@progbits\n.globl _start\n_start:\n ret\n.bss\n.space ${used}\n"
    )
    execute_process(
        COMMAND "${MC}" --triple=rd32i --filetype=obj "${WORK}/boundary.s" -o "${WORK}/boundary.o"
        COMMAND_ERROR_IS_FATAL ANY
    )
    execute_process(
        COMMAND
            "${LLD}" -flavor gnu -L "${MAP_DIR}" -T "${SCRIPT}" "${WORK}/boundary.o" -o
            "${WORK}/boundary.elf"
        RESULT_VARIABLE status
        ERROR_VARIABLE diagnostic
    )
    if(
        (extra EQUAL 0 AND NOT status EQUAL 0)
        OR (extra EQUAL 1 AND (status EQUAL 0 OR NOT diagnostic MATCHES "static SRAM overlaps"))
    )
        message(
            FATAL_ERROR
            "Unexpected stack boundary result for ${used} static bytes: ${status} ${diagnostic}"
        )
    endif()
endforeach()

# A referenced libc heap requires 24 aligned bytes. A byte of added static
# storage moves its start to the next 8-byte boundary, leaving only 16 bytes.
foreach(extra IN ITEMS 0 1)
    math(EXPR used "${SRAM_BYTES} - ${stack_bytes} - 24 + ${extra}")
    file(
        WRITE "${WORK}/heap.s"
        "
    .section .text.start,\"ax\",@progbits
    .globl _start
_start:
    ret
    .long _end, __llvm_libc_heap_limit
    .bss
    .space ${used}
"
    )
    execute_process(
        COMMAND "${MC}" --triple=rd32i --filetype=obj "${WORK}/heap.s" -o "${WORK}/heap.o"
        COMMAND_ERROR_IS_FATAL ANY
    )
    execute_process(
        COMMAND
            "${LLD}" -flavor gnu -L "${MAP_DIR}" -T "${SCRIPT}" "${WORK}/heap.o" -o
            "${WORK}/heap.elf"
        RESULT_VARIABLE status
        ERROR_VARIABLE diagnostic
    )
    if(
        (extra EQUAL 0 AND NOT status EQUAL 0)
        OR (
            extra EQUAL 1
            AND (status EQUAL 0 OR NOT diagnostic MATCHES "insufficient space for the libc heap")
        )
    )
        message(
            FATAL_ERROR
            "Unexpected libc heap boundary result for ${used} static bytes: ${status} ${diagnostic}"
        )
    endif()
endforeach()

# The same last heap fixture must fit when the stack has its own memory.
# Put the stack below writable data so subtracting from its top cannot
# accidentally give the heap a valid upper bound.
file(
    WRITE "${WORK}/memory.ld"
    "MEMORY {
        ROM (rx) : ORIGIN = 0, LENGTH = 4096
        STACK (rw) : ORIGIN = 0x10000000, LENGTH = ${stack_bytes}
        SRAM (rw) : ORIGIN = 0x22000000, LENGTH = ${SRAM_BYTES}
    }
    ASSERT(__stack_top == 0x10000000 + ${stack_bytes}, \"wrong stack top\")
    ASSERT(__llvm_libc_heap_limit == 0x22000000 + ${SRAM_BYTES}, \"wrong heap limit\")
"
)
set(split_link
    -L
    "${WORK}"
    -T
    "${SCRIPT}"
    "${WORK}/heap.o"
    -o
    "${WORK}/split.elf"
)
execute_process(COMMAND "${LLD}" -flavor gnu ${split_link} COMMAND_ERROR_IS_FATAL ANY)
math(EXPR oversized "${stack_bytes} + 16")
execute_process(
    COMMAND "${LLD}" -flavor gnu "--defsym=__stack_reserve=${oversized}" ${split_link}
    RESULT_VARIABLE status
    ERROR_VARIABLE diagnostic
)
if(status EQUAL 0 OR NOT diagnostic MATCHES "stack reservation exceeds stack region")
    message(FATAL_ERROR "Expected split stack overflow: ${status} ${diagnostic}")
endif()
