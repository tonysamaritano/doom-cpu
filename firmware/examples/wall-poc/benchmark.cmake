execute_process(
    COMMAND "${READOBJ}" --symbols "${IMAGE}.elf"
    OUTPUT_VARIABLE symbols
    COMMAND_ERROR_IS_FATAL ANY
)
foreach(marker IN ITEMS begin end)
    if(NOT symbols MATCHES "Name: wall_draw_${marker} [^\n]*\n +Value: (0x[0-9A-Fa-f]+)")
        message(FATAL_ERROR "Missing wall_draw_${marker} symbol")
    endif()
    set(${marker}_pc "${CMAKE_MATCH_1}")
endforeach()
execute_process(
    COMMAND
        "${SIM}" --measure "${begin_pc}" "${end_pc}" --expect "${EXPECTED_LINE}\n" "${IMAGE}.bin"
    COMMAND_ERROR_IS_FATAL ANY
)
