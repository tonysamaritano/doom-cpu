cmake_minimum_required(VERSION 3.28)
file(MAKE_DIRECTORY "${WORK}")
set(converter "${CMAKE_CURRENT_LIST_DIR}/../../cmake/flows/xc7/rom.cmake")
file(WRITE "${WORK}/image" "ABCDE")
set(command "${CMAKE_COMMAND}" "-DINPUT=${WORK}/image" "-DOUTPUT=${WORK}/boot.mem")
execute_process(COMMAND ${command} -DSIZE=12 -P "${converter}" COMMAND_ERROR_IS_FATAL ANY)
file(READ "${WORK}/boot.mem" result)
if(NOT result STREQUAL "44434241\n00000045\n00000000\n")
    message(FATAL_ERROR "Incorrect little-endian word packing or padding")
endif()
foreach(size IN ITEMS 4 6 8)
    if(size EQUAL 8)
        file(WRITE "${WORK}/image" "")
    endif()
    execute_process(
        COMMAND ${command} "-DSIZE=${size}" -P "${converter}"
        RESULT_VARIABLE status
        ERROR_VARIABLE error
    )
    if(status EQUAL 0 OR NOT error MATCHES "Invalid .*byte image")
        message(FATAL_ERROR "Invalid input for ${size}-byte ROM was not rejected: ${error}")
    endif()
endforeach()
