# Digest of the original 13-word reset ROM, independent of the assembler.
file(SHA256 "${ROM}" digest)
if(NOT digest STREQUAL "4cdab38caf733ff74367d3e15be301bbe983f6df1a2c4ebf8f0529ff4f5af974")
    message(FATAL_ERROR "Assembled boot ROM differs from the reference image: ${digest}")
endif()
execute_process(COMMAND "${SIM}" "${ROM}" RESULT_VARIABLE status OUTPUT_VARIABLE bytes
    ERROR_VARIABLE diagnostic TIMEOUT 10)
if(NOT status STREQUAL "0" OR NOT bytes STREQUAL "OK\n")
    message(FATAL_ERROR "Boot returned ${status} with serial output [${bytes}]: ${diagnostic}")
endif()
