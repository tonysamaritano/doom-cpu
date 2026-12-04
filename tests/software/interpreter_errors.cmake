cmake_minimum_required(VERSION 3.28)

file(MAKE_DIRECTORY "${WORK}")
set(rom "${WORK}/test.bin")
set(frame "${WORK}/frame.ppm")
function(expect_failure code message)
    execute_process(COMMAND "${SIM}" ${ARGN} "${rom}"
        RESULT_VARIABLE status OUTPUT_VARIABLE uart ERROR_VARIABLE diagnostic TIMEOUT 5)
    if(NOT status STREQUAL code OR NOT diagnostic MATCHES "${message}" OR NOT uart STREQUAL "")
        message(FATAL_ERROR "Unexpected runner result ${status}, UART [${uart}], stderr [${diagnostic}]")
    endif()
endfunction()

# One byte is sufficient. The loader zero-extends the last ROM word.
string(ASCII 15 jump_to_self)
file(WRITE "${rom}" "${jump_to_self}")
expect_failure(2 "UART marker timed out" --profile rd32i-base --max-steps 17 --stop-on-line OK)
file(REMOVE "${frame}")
expect_failure(2 "Incomplete SPI LCD frame" --profile rd32im-doom --max-steps 17 --frame-out "${frame}")
if(EXISTS "${frame}")
    message(FATAL_ERROR "Incomplete LCD transaction produced a capture")
endif()

# MUL at reset traps on base silicon. The empty trap vector faults again.
string(ASCII 97 multiply)
file(WRITE "${rom}" "${multiply}")
expect_failure(1 "Nested fault; trap PC=0x00000000 cause=2 value=0x00000061" --profile rd32i-base --max-steps 2)
