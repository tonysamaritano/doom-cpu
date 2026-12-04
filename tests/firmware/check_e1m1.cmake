file(REMOVE "${FRAME}")
execute_process(COMMAND "${SIM}" ${DISPLAY_ARGS} --framebuffer-out "${FRAME}" "${ROM}"
    COMMAND_ERROR_IS_FATAL ANY)
file(SHA256 "${FRAME}" actual)
if(NOT actual STREQUAL "a11f505018f73a89b05f0e4e18cd4f1780298f229d7bead373452171450befbf")
    message(FATAL_ERROR "Unexpected E1M1 framebuffer SHA-256: ${actual}")
endif()
