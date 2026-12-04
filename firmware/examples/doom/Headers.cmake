set(doom_libc_include "${PROJECT_SOURCE_DIR}/toolchain/llvm-project/libc/include")
set(doom_header_generator "${doom_libc_include}/../utils/hdrgen")
set(doom_generated_include "${output}/include")
file(GLOB doom_header_generator_modules CONFIGURE_DEPENDS "${doom_header_generator}/hdrgen/*.py")

# Generate declarations from LLVM libc's public specifications. The bare-metal
# runtime generates only declarations for the entry points it implements.
set(doom_header_dependencies "")
foreach(header IN ITEMS assert ctype errno fcntl inttypes math stdio stdlib string strings sys/param sys/stat unistd)
    set(specification "${doom_libc_include}/${header}.yaml")
    set(generated "${doom_generated_include}/${header}.h")
    file(RELATIVE_PATH specification_arg "${CMAKE_CURRENT_BINARY_DIR}" "${specification}")
    file(RELATIVE_PATH generated_arg "${CMAKE_CURRENT_BINARY_DIR}" "${generated}")
    set(entry_points "")
    if(header STREQUAL "math")
        # The full math header also declares a function using _Float16, which
        # the RD32I target cannot parse.
        set(entry_points --entry-point=fabs)
    endif()
    add_custom_command(
        OUTPUT "${generated}"
        COMMAND "${DOOM_CPU_LIBC_PYTHON}" -B "${doom_header_generator}/main.py"
            "${specification_arg}" --output "${generated_arg}" --depfile "${generated_arg}.d"
            --write-if-changed ${entry_points}
        DEPENDS "${specification}" "${doom_header_generator}/main.py" ${doom_header_generator_modules}
        DEPFILE "${generated}.d"
        VERBATIM
    )
    list(APPEND doom_header_dependencies "${generated}")
endforeach()
add_custom_target(doom-rd32im-headers DEPENDS ${doom_header_dependencies})

# LLVM libc's generated sys/stat.h refers to support headers with ../ paths.
set(doom_header_options -nostdlibinc
    -isystem "${CMAKE_CURRENT_LIST_DIR}/include"
    -isystem "${doom_generated_include}"
    -isystem "${doom_libc_include}"
    -isystem "${doom_libc_include}/sys"
)
