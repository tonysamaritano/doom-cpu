file(REMOVE "${FRAME}")
execute_process(
    COMMAND "${SIM}" ${ARGS} "${FRAME}" --stop-on-line "${STOP_LINE}" "${ROM}"
    COMMAND_ERROR_IS_FATAL ANY
)
file(SHA256 "${FRAME}" digest)
if(NOT digest STREQUAL "${SHA256}")
    message(FATAL_ERROR "Unexpected LCD frame at ${STOP_LINE}: ${digest}")
endif()
