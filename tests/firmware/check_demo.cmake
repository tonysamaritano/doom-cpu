set(frame "${DIR}/frame8.ppm")
file(REMOVE "${frame}")
execute_process(COMMAND "${SIM}" --cycles 200000000 --spi-lcd --framebuffer-out "${frame}"
    --stop-on-line "DEMO1 FRAME 8" "${DIR}/doom-demo.bin" COMMAND_ERROR_IS_FATAL ANY)
file(SHA256 "${frame}" digest)
if(NOT digest STREQUAL "3b5113406d1cd0248fa58cc5250fd53c32f8f7355e650ffa0ad80441a3ca9577")
    message(FATAL_ERROR "Unexpected DEMO1 LCD frame 8: ${digest}")
endif()
