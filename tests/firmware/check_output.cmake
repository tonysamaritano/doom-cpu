if(NOT EXISTS "${SIM}" OR NOT EXISTS "${ROM}")
    message(
        FATAL_ERROR
        "Firmware test artifacts are missing. Build the selected firmware test target to prepare this runner and ROM.\n"
        "Simulator: ${SIM}\nROM: ${ROM}"
    )
endif()
if(DEFINED EXPECTED_SHA256 AND NOT EXPECTED_SHA256 STREQUAL "")
    file(SHA256 "${ROM}" digest)
    if(NOT digest STREQUAL EXPECTED_SHA256)
        message(FATAL_ERROR "Assembled boot ROM differs from the reference image: ${digest}")
    endif()
endif()
if(NOT DEFINED EXPECTED_LINE OR EXPECTED_LINE STREQUAL "")
    set(EXPECTED_LINE "OK")
endif()
if(DEFINED PROFILE)
    set(args --profile "${PROFILE}" --stop-on-line "${EXPECTED_LINE}")
else()
    set(args --expect "${EXPECTED_LINE}\n")
endif()
execute_process(
    COMMAND "${SIM}" ${args} "${ROM}"
    RESULT_VARIABLE status
    OUTPUT_VARIABLE bytes
    ERROR_VARIABLE diagnostic
    TIMEOUT 10
)
if(NOT status STREQUAL "0" OR NOT bytes STREQUAL "${EXPECTED_LINE}\n")
    message(FATAL_ERROR "Boot returned ${status} with serial output [${bytes}]: ${diagnostic}")
endif()
