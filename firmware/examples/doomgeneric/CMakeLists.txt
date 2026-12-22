set(engine "${PROJECT_SOURCE_DIR}/third_party/doomgeneric/doomgeneric")
if(NOT EXISTS "${engine}/doomgeneric.c")
    add_custom_target(
        doomgeneric-source
        COMMAND
            "${CMAKE_COMMAND}" -E echo
            "Run git submodule update --init third_party/doomgeneric and reconfigure"
        COMMAND "${CMAKE_COMMAND}" -E false
        VERBATIM
    )
    add_custom_target(doom-index-uncompressed DEPENDS doomgeneric-source)
    add_custom_target(doom-index-uncompressed-rd32i DEPENDS doomgeneric-source)
    add_custom_target(doom-index-uncompressed-rd32imd DEPENDS doomgeneric-source)
    add_custom_target(doom-index-uncompressed-rd32imd-tp DEPENDS doomgeneric-source)
    add_custom_target(doom-index-uncompressed-rd32imd-tp1 DEPENDS doomgeneric-source)
    add_custom_target(doom-index-live-rd32imd-tp DEPENDS doomgeneric-source)
    add_custom_target(doom-index-live-rd32imd-tp1 DEPENDS doomgeneric-source)
    return()
endif()

include(Engine.cmake)
include(Headers.cmake)

set(benchmark_platform "${CMAKE_CURRENT_SOURCE_DIR}/benchmark_platform.c")
add_executable(
    doomgeneric_index_reference
    EXCLUDE_FROM_ALL
    ${doomgeneric_sources}
    "${benchmark_platform}"
)
target_include_directories(doomgeneric_index_reference PRIVATE "${engine}")
target_compile_definitions(
    doomgeneric_index_reference
    PRIVATE ${doomgeneric_defines} DOOMGENERIC_BENCH_NATIVE
)
target_compile_options(doomgeneric_index_reference PRIVATE -O2 ${doomgeneric_compile_options})
set_target_properties(
    doomgeneric_index_reference
    PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/doomgeneric_index_reference"
)

function(add_doomgeneric_image profile image)
    get_property(arch GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.CORE")
    get_property(instances GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.INSTANCES")
    set(output "${PROJECT_BINARY_DIR}/targets/${image}")
    file(MAKE_DIRECTORY "${output}")
    set(objects "")
    get_property(march GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${arch}.MARCH")
    set(options
        "-march=${march}"
        ${doomgeneric_header_options}
        "-I${engine}"
        -ffunction-sections
        -fdata-sections
        ${doomgeneric_compile_options}
        ${doomgeneric_guest_warnings}
    )
    set(defines "")
    foreach(define IN LISTS doomgeneric_defines)
        list(APPEND defines "-D${define}")
    endforeach()
    set(library doomgeneric)
    set(source_headers ${doomgeneric_port_headers})
    set(sources ${doomgeneric_sources})
    set(image_options "")
    if("tp0" IN_LIST instances)
        set(library doomgeneric-tp)
        set(sources ${doomgeneric_tp_sources})
        list(
            APPEND options
            "-I${PROJECT_SOURCE_DIR}/firmware/platforms/tp0"
            "-I${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}"
            "-I${output}"
        )
        list(
            APPEND source_headers
            "${output}/soc.h"
            "${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}/texel_pipeline_regs.h"
        )
    elseif("tp1" IN_LIST instances)
        set(library doomgeneric-tp1)
        set(sources ${doomgeneric_tp1_sources})
        set(tp1_platform "${PROJECT_SOURCE_DIR}/firmware/platforms/tp1")
        # Zone diagnostics embed __FILE__. Normalize both upstream and staged
        # sources so the benchmark ROM and its timing receipt can be reproduced.
        set(image_options
            "-ffile-prefix-map=${PROJECT_SOURCE_DIR}/="
            "-ffile-prefix-map=${PROJECT_BINARY_DIR}/=build/"
        )
        list(APPEND options ${image_options})
        list(
            APPEND options
            "-I${tp1_platform}"
            "-I${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}"
            "-I${CMAKE_CURRENT_SOURCE_DIR}"
            "-I${output}"
        )
        list(
            APPEND source_headers
            "${output}/soc.h"
            "${tp1_platform}/texel_pipeline_v1.h"
            "${CMAKE_CURRENT_SOURCE_DIR}/doom_tp1.h"
            "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}/texel_pipeline_v1_regs.h"
        )
    elseif(arch STREQUAL "rd32imd")
        set(sources ${doomgeneric_d_sources})
    endif()
    foreach(source IN LISTS sources doomgeneric_guest_sources)
        cmake_path(GET source STEM name)
        doom_cpu_compile_source(
            "${name}"
            "${source}"
            "${output}"
            O2
            OPTIONS ${options} ${defines}
            DEPENDS doomgeneric-headers ${source_headers}
        )
        list(APPEND objects "${output}/${name}.o")
    endforeach()

    set(archive "${output}/libdoomgeneric.a")
    doom_cpu_archive_objects("${archive}" "${CMAKE_CURRENT_SOURCE_DIR}/Engine.cmake" ${objects})
    add_custom_target(${arch}-${library} DEPENDS "${archive}")
    add_dependencies(${arch}-${library} clang llvm-archive-tools)
    set_target_properties(
        ${arch}-${library}
        PROPERTIES
            DOOM_CPU_ARCHIVE "${archive}"
            DOOM_CPU_C_OPTIONS "-I${engine};${doomgeneric_header_options}"
    )

    doom_cpu_add_firmware_image(
        ${image}
        PROFILE ${profile}
        STARTUP CRT0
        CONSOLE STDIO
        SOURCES "${benchmark_platform}" benchmark_markers.S wad.S
        LIBRARIES ${library} libc builtins
        ASM_INCLUDES "${doomgeneric_wad}"
        C_HEADERS stdio.h stdlib.h string.h
        C_OPTIONS ${defines} ${image_options} -ffunction-sections -fdata-sections
        LINK_OPTIONS --gc-sections --defsym=__stack_reserve=65536
    )
    add_dependencies(${image} doomgeneric-headers doomgeneric-wad)
endfunction()

add_doomgeneric_image(rd32im-index-bench doom-index-uncompressed)
add_doomgeneric_image(rd32i-index-bench doom-index-uncompressed-rd32i)
add_doomgeneric_image(rd32imd-index-bench doom-index-uncompressed-rd32imd)
add_doomgeneric_image(rd32imd-tp-index-bench doom-index-uncompressed-rd32imd-tp)
add_doomgeneric_image(rd32imd-tp1-index-bench doom-index-uncompressed-rd32imd-tp1)

if(BUILD_TESTING)
    set(tp1_image "${PROJECT_BINARY_DIR}/targets/doom-index-uncompressed-rd32imd-tp1")
    add_executable(
        doom-tp1-zone-test
        EXCLUDE_FROM_ALL
        "${PROJECT_SOURCE_DIR}/tests/software/doom_tp1_zone.c"
        "${tp1_prepared}/z_zone.c"
    )
    target_include_directories(
        doom-tp1-zone-test
        PRIVATE
            "${engine}"
            "${CMAKE_CURRENT_SOURCE_DIR}"
            "${PROJECT_SOURCE_DIR}/firmware/platforms/tp1"
            "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}"
            "${tp1_image}"
    )
    target_compile_features(doom-tp1-zone-test PRIVATE c_std_17)
    set_target_properties(
        doom-tp1-zone-test
        PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/doom-tp1-zone-test"
    )
    add_test(NAME doom.tp1.zone-pressure COMMAND doom-tp1-zone-test)
    set_tests_properties(doom.tp1.zone-pressure PROPERTIES LABELS doom)
endif()

foreach(tp IN ITEMS tp tp1)
    doom_cpu_add_firmware_image(
        doom-index-live-rd32imd-${tp}
        PROFILE rd32imd-${tp}-index-bench
        STARTUP CRT0
        CONSOLE STDIO
        SOURCES live_platform.c benchmark_markers.S wad.S
        LIBRARIES doomgeneric-${tp} libc builtins
        ASM_INCLUDES "${doomgeneric_wad}"
        C_HEADERS stdio.h stdlib.h string.h
        C_OPTIONS -ffunction-sections -fdata-sections
        LINK_OPTIONS --gc-sections --defsym=__stack_reserve=65536
    )
    add_dependencies(doom-index-live-rd32imd-${tp} doomgeneric-headers doomgeneric-wad)
endforeach()
