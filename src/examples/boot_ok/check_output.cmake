execute_process(COMMAND "${SIM}" RESULT_VARIABLE status OUTPUT_VARIABLE bytes
    ERROR_VARIABLE diagnostic TIMEOUT 10)
if(NOT status STREQUAL "0" OR NOT bytes STREQUAL "OK\n")
    message(FATAL_ERROR "Boot returned ${status} with serial output [${bytes}]: ${diagnostic}")
endif()
