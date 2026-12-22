set(libc_headers "${PROJECT_SOURCE_DIR}/toolchain/llvm-project/libc/include")
set(header_generator "${libc_headers}/../utils/hdrgen")
set(generated_headers "${PROJECT_BINARY_DIR}/targets/doomgeneric-headers/include")
file(GLOB generator_modules CONFIGURE_DEPENDS "${header_generator}/hdrgen/*.py")

# The installed bare-metal headers declare the libc entry points that are
# available on every image. DoomGeneric also uses declarations for its shims.
set(header_outputs "")
foreach(
    header
    IN
    ITEMS assert ctype errno fcntl inttypes math signal stdio stdlib string strings sys/stat unistd
)
    set(specification "${libc_headers}/${header}.yaml")
    set(generated "${generated_headers}/${header}.h")
    file(RELATIVE_PATH specification_arg "${CMAKE_CURRENT_BINARY_DIR}" "${specification}")
    file(RELATIVE_PATH generated_arg "${CMAKE_CURRENT_BINARY_DIR}" "${generated}")
    set(entry_points "")
    if(header STREQUAL "math")
        # The full header contains _Float16, which RD32I does not support.
        set(entry_points --entry-point=fabs)
    endif()
    add_custom_command(
        OUTPUT "${generated}"
        COMMAND
            "${DOOM_CPU_LIBC_PYTHON}" -B "${header_generator}/main.py" "${specification_arg}"
            --output "${generated_arg}" --depfile "${generated_arg}.d" --write-if-changed
            ${entry_points}
        DEPENDS "${specification}" "${header_generator}/main.py" ${generator_modules}
        DEPFILE "${generated}.d"
        VERBATIM
    )
    list(APPEND header_outputs "${generated}")
endforeach()
add_custom_target(doomgeneric-headers DEPENDS ${header_outputs})
set(doomgeneric_port_headers
    "${CMAKE_CURRENT_LIST_DIR}/include/stdio.h"
    "${CMAKE_CURRENT_LIST_DIR}/include/sys/types.h"
)
set(doomgeneric_header_options
    -nostdlibinc
    -isystem
    "${CMAKE_CURRENT_LIST_DIR}/include"
    -isystem
    "${generated_headers}"
    -isystem
    "${libc_headers}"
    -isystem
    "${libc_headers}/sys"
)
