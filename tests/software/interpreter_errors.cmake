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

foreach(watch IN ITEMS ":1" "0:" "0:0" "100000000:1" "ffffffff:2" "0:18446744073709551616")
    expect_failure(1 "Usage:" --profile rd32i-base --watch "${watch}")
endforeach()
expect_failure(1 "Usage:" --profile rd32i-base --watch "0:1" --watch "0:")

# addi r1,r3,-1; sw r1,-4(r3); jal r0,0. The watch overlaps the last byte.
string(ASCII 131 128 241 255 11 174 17 254 store_at_end)
file(WRITE "${rom}" "${store_at_end}${jump_to_self}")
set(snapshot "${WORK}/snapshot.bin")
file(REMOVE "${snapshot}")
execute_process(COMMAND "${SIM}" --profile rd32i-base --max-steps 3
    --watch "ffffffff:1" --snapshot "${snapshot}" "${rom}"
    RESULT_VARIABLE status OUTPUT_VARIABLE uart ERROR_VARIABLE diagnostic TIMEOUT 5)
if(NOT status STREQUAL "0" OR NOT uart STREQUAL "" OR NOT diagnostic MATCHES
    "WATCH frame=0 step=2 pc=0x00000004 address=0xfffffffc width=4 value=0xffffffff")
    message(FATAL_ERROR "Unexpected watch result ${status}, UART [${uart}], stderr [${diagnostic}]")
endif()

file(SIZE "${snapshot}" snapshot_bytes)
file(READ "${snapshot}" snapshot_header LIMIT 148 HEX)
string(REPEAT "00000000" 30 other_registers)
# Magic, PC=8, r0=0, r1=0xffffffff, remaining registers, SRAM at 0x10000000.
set(expected_header "5244534e415031000800000000000000ffffffff${other_registers}0000001000400000")
if(NOT snapshot_header STREQUAL expected_header OR NOT snapshot_bytes EQUAL 16532)
    message(FATAL_ERROR "Unexpected snapshot size ${snapshot_bytes} or header ${snapshot_header}")
endif()

file(SHA256 "${snapshot}" before_timeout)
expect_failure(2 "UART marker timed out" --profile rd32i-base --max-steps 1
    --stop-on-line OK --snapshot "${snapshot}")
file(SHA256 "${snapshot}" after_timeout)
if(NOT after_timeout STREQUAL before_timeout)
    message(FATAL_ERROR "Timed-out capture overwrote the previous snapshot")
endif()
