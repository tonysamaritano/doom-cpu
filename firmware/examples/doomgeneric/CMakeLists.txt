set(engine "${PROJECT_SOURCE_DIR}/third_party/doomgeneric/doomgeneric")
if(NOT EXISTS "${engine}/doomgeneric.c")
    add_custom_target(doomgeneric-source
        COMMAND "${CMAKE_COMMAND}" -E echo "Run git submodule update --init third_party/doomgeneric and reconfigure"
        COMMAND "${CMAKE_COMMAND}" -E false VERBATIM)
    add_custom_target(doom-index-uncompressed DEPENDS doomgeneric-source)
    add_custom_target(doom-index-uncompressed-rd32i DEPENDS doomgeneric-source)
    add_custom_target(doom-index-uncompressed-rd32imd DEPENDS doomgeneric-source)
    return()
endif()

include(Engine.cmake)
include(Headers.cmake)

set(benchmark_platform "${CMAKE_CURRENT_SOURCE_DIR}/benchmark_platform.c")
add_executable(doomgeneric_index_reference EXCLUDE_FROM_ALL
    ${doomgeneric_sources} "${benchmark_platform}")
target_include_directories(doomgeneric_index_reference PRIVATE "${engine}")
target_compile_definitions(doomgeneric_index_reference PRIVATE
    ${doomgeneric_defines} DOOMGENERIC_BENCH_NATIVE)
target_compile_options(doomgeneric_index_reference PRIVATE -O2 ${doomgeneric_compile_options})
set_target_properties(doomgeneric_index_reference PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/doomgeneric_index_reference")

function(add_doomgeneric_image arch image)
    set(output "${PROJECT_BINARY_DIR}/targets/${image}")
    file(MAKE_DIRECTORY "${output}")
    set(objects "")
    get_property(march GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${arch}.MARCH")
    set(options "-march=${march}" ${doomgeneric_header_options} "-I${engine}"
        -ffunction-sections -fdata-sections
        ${doomgeneric_compile_options} ${doomgeneric_guest_warnings})
    set(defines "")
    foreach(define IN LISTS doomgeneric_defines)
        list(APPEND defines "-D${define}")
    endforeach()
    set(sources ${doomgeneric_sources})
    if(arch STREQUAL "rd32imd")
        set(sources ${doomgeneric_d_sources})
    endif()
    foreach(source IN LISTS sources doomgeneric_guest_sources)
        cmake_path(GET source STEM name)
        doom_cpu_compile_source("${name}" "${source}" "${output}" O2
            OPTIONS ${options} ${defines}
            DEPENDS doomgeneric-headers ${doomgeneric_port_headers})
        list(APPEND objects "${output}/${name}.o")
    endforeach()

    set(archive "${output}/libdoomgeneric.a")
    doom_cpu_archive_objects("${archive}" "${CMAKE_CURRENT_SOURCE_DIR}/Engine.cmake" ${objects})
    add_custom_target(${arch}-doomgeneric DEPENDS "${archive}")
    add_dependencies(${arch}-doomgeneric clang llvm-archive-tools)
    set_target_properties(${arch}-doomgeneric PROPERTIES
        DOOM_CPU_ARCHIVE "${archive}"
        DOOM_CPU_C_OPTIONS "-I${engine};${doomgeneric_header_options}")

    doom_cpu_add_firmware_image(${image}
        PROFILE ${arch}-index-bench STARTUP CRT0 CONSOLE STDIO
        SOURCES "${benchmark_platform}" benchmark_markers.S wad.S
        LIBRARIES doomgeneric libc builtins ASM_INCLUDES "${doomgeneric_wad}"
        C_HEADERS stdio.h stdlib.h string.h
        C_OPTIONS ${defines} -ffunction-sections -fdata-sections
        LINK_OPTIONS --gc-sections --defsym=__stack_reserve=65536)
    add_dependencies(${image} doomgeneric-headers doomgeneric-wad)
endfunction()

add_doomgeneric_image(rd32im doom-index-uncompressed)
add_doomgeneric_image(rd32i doom-index-uncompressed-rd32i)
add_doomgeneric_image(rd32imd doom-index-uncompressed-rd32imd)
