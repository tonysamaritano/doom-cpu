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
    add_custom_target(arty-demo1-reference DEPENDS doomgeneric-source)
    add_custom_target(arty-demo1-game DEPENDS doomgeneric-source)
    add_custom_target(arty-demo1-game-tp1 DEPENDS doomgeneric-source)
    add_custom_target(arty-demo1-game-lcd DEPENDS doomgeneric-source)
    add_custom_target(arty-e1m1-reference DEPENDS doomgeneric-source)
    add_custom_target(arty-e1m1-game DEPENDS doomgeneric-source)
    add_custom_target(arty-e1m1-game-tp1 DEPENDS doomgeneric-source)
    add_custom_target(nuttx-doom DEPENDS doomgeneric-source)
    add_custom_target(check-nuttx-doom DEPENDS doomgeneric-source)
    return()
endif()

include(Engine.cmake)
include(Headers.cmake)

set(benchmark_platform "${CMAKE_CURRENT_SOURCE_DIR}/benchmark_platform.c")
set(reference_sources ${doomgeneric_sources})
list(REMOVE_ITEM reference_sources "${engine}/r_data.c" "${engine}/r_things.c")
add_library(doomgeneric_reference_engine OBJECT EXCLUDE_FROM_ALL ${reference_sources})
target_include_directories(doomgeneric_reference_engine PUBLIC "${engine}")
target_compile_definitions(
    doomgeneric_reference_engine
    PUBLIC ${doomgeneric_defines} DOOMGENERIC_BENCH_NATIVE
)
target_compile_options(doomgeneric_reference_engine PUBLIC -O2 ${doomgeneric_compile_options})
function(add_doomgeneric_reference target platform renderer)
    add_executable(
        ${target}
        EXCLUDE_FROM_ALL
        "${platform}"
        "${renderer}/r_data.c"
        "${renderer}/r_things.c"
    )
    target_link_libraries(${target} PRIVATE doomgeneric_reference_engine)
    set_target_properties(
        ${target}
        PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/${target}"
    )
endfunction()

add_doomgeneric_reference(doomgeneric_index_reference "${benchmark_platform}" "${engine}")
add_doomgeneric_reference(doomgeneric_e1m1_reference e1m1_platform.c "${engine}")
set(e1m1_reference "${PROJECT_BINARY_DIR}/targets/arty-e1m1-reference")
set(e1m1_check "${CMAKE_CURRENT_SOURCE_DIR}/CheckE1M1.cmake")
file(MAKE_DIRECTORY "${e1m1_reference}")
add_custom_command(
    OUTPUT "${e1m1_reference}/frame.idx"
    COMMAND doomgeneric_e1m1_reference "${doomgeneric_wad}" frame.idx.tmp
    COMMAND "${CMAKE_COMMAND}" "-DOUTPUT=${e1m1_reference}/frame.idx" -P "${e1m1_check}"
    WORKING_DIRECTORY "${e1m1_reference}"
    DEPENDS doomgeneric_e1m1_reference doomgeneric-wad "${doomgeneric_wad}" "${e1m1_check}"
    VERBATIM
)
add_custom_target(arty-e1m1-reference DEPENDS "${e1m1_reference}/frame.idx")

add_doomgeneric_reference(doomgeneric_demo1_reference "${benchmark_platform}" "${demo1_dir}")
target_compile_definitions(doomgeneric_demo1_reference PRIVATE ARTY_DEMO1=1)
set(demo1_reference "${PROJECT_BINARY_DIR}/targets/arty-demo1-reference")
set(demo1_check "${CMAKE_CURRENT_SOURCE_DIR}/CheckDemo1.cmake")
set(demo1_files
    hashes.bin
    palettes.bin
    frame-1.idx
    frame-40.idx
    frame-5026.idx
)
list(TRANSFORM demo1_files PREPEND "${demo1_reference}/")
file(MAKE_DIRECTORY "${demo1_reference}/pending")
add_custom_command(
    OUTPUT ${demo1_files}
    COMMAND doomgeneric_demo1_reference "${doomgeneric_wad}" pending
    COMMAND "${CMAKE_COMMAND}" -P "${demo1_check}"
    WORKING_DIRECTORY "${demo1_reference}"
    DEPENDS
        doomgeneric_demo1_reference
        doomgeneric-wad
        "${doomgeneric_wad}"
        "${demo1_check}"
        "${CMAKE_CURRENT_SOURCE_DIR}/demo1-pins.json"
    VERBATIM
)
add_custom_target(arty-demo1-reference DEPENDS ${demo1_files})

# Zone diagnostics embed __FILE__ in the ROM. Use the same names for
# upstream and staged files in every checkout, including live images.
set(doomgeneric_paths
    "-ffile-prefix-map=${PROJECT_SOURCE_DIR}/="
    "-ffile-prefix-map=${PROJECT_BINARY_DIR}/=build/"
)

function(add_doomgeneric_image profile image)
    cmake_parse_arguments(PARSE_ARGV 2 GAME "E1M1;DEMO1" "" "")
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
    set(image_options ${doomgeneric_paths})
    list(APPEND options ${doomgeneric_paths})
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
    elseif(arch STREQUAL "rd32imd" OR GAME_E1M1 OR GAME_DEMO1)
        set(sources ${doomgeneric_d_sources})
    endif()
    set(platform_sources "${benchmark_platform}" benchmark_markers.S)
    set(link_options --gc-sections --defsym=__stack_reserve=65536)
    if(GAME_E1M1 OR GAME_DEMO1)
        set(platform_sources e1m1_platform.c arty_memory.c)
        get_property(graphics GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.WINDOW.GRAPHICS.BASE")
        list(APPEND link_options "--defsym=doom_framebuffer=${graphics}")
        if("tp1" IN_LIST instances)
            set(library doomgeneric-e1m1-tp1)
            set(sources ${doomgeneric_arty_game_sources})
            list(
                APPEND source_headers
                "${CMAKE_CURRENT_SOURCE_DIR}/arty_tp1.h"
                "${CMAKE_CURRENT_SOURCE_DIR}/arty_edges.h"
                "${CMAKE_CURRENT_SOURCE_DIR}/arty_samples.h"
            )
            list(APPEND image_options "-I${tp1_platform}" "-I${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}")
        endif()
    endif()
    if(GAME_DEMO1)
        set(platform_sources "${benchmark_platform}" arty_memory.c)
        list(APPEND image_options -DARTY_DEMO1=1)
        if("tp1" IN_LIST instances)
            set(library doomgeneric-demo1-tp1)
            if("lcd" IN_LIST instances)
                set(library doomgeneric-demo1-lcd)
                list(APPEND options -DARTY_LCD=1)
            endif()
            list(APPEND options -DARTY_DEMO1=1)
            list(APPEND source_headers "${CMAKE_CURRENT_SOURCE_DIR}/arty_fuzz.h")
            set(sources ${demo1_tp1_sources})
        else()
            set(library doomgeneric-demo1)
            list(
                REMOVE_ITEM sources
                "${engine}/r_data.c"
                "${engine}/r_plane.c"
                "${engine}/r_things.c"
            )
            list(TRANSFORM sources REPLACE "^.*/st_lib[.]c$" "${demo1_dir}/st_lib.c")
            list(APPEND sources ${demo1_cpu_sources})
            list(APPEND options "-I${CMAKE_CURRENT_SOURCE_DIR}")
            list(APPEND source_headers "${CMAKE_CURRENT_SOURCE_DIR}/demo1_cpu.h")
        endif()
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
        SOURCES ${platform_sources} wad.S
        LIBRARIES ${library} libc builtins
        ASM_INCLUDES "${doomgeneric_wad}"
        C_HEADERS stdio.h stdlib.h string.h
        C_OPTIONS ${defines} ${image_options} -ffunction-sections -fdata-sections
        LINK_OPTIONS ${link_options}
    )
    add_dependencies(${image} doomgeneric-headers doomgeneric-wad)
endfunction()

add_doomgeneric_image(rd32im-index-bench doom-index-uncompressed)
add_doomgeneric_image(rd32i-index-bench doom-index-uncompressed-rd32i)
add_doomgeneric_image(rd32imd-index-bench doom-index-uncompressed-rd32imd)
add_doomgeneric_image(rd32imd-tp-index-bench doom-index-uncompressed-rd32imd-tp)
add_doomgeneric_image(rd32imd-tp1-index-bench doom-index-uncompressed-rd32imd-tp1)
add_doomgeneric_image(rd32imd-e1m1 arty-e1m1-game E1M1)
add_doomgeneric_image(rd32imd-e1m1-tp1 arty-e1m1-game-tp1 E1M1)
add_doomgeneric_image(rd32imd-demo1 arty-demo1-game DEMO1)
add_doomgeneric_image(rd32imd-demo1-tp1 arty-demo1-game-tp1 DEMO1)
add_doomgeneric_image(rd32imd-demo1-lcd arty-demo1-game-lcd DEMO1)

set(input_source "${prepared}/console_input_events.c")
doomgeneric_patch_source(
    "${engine}/i_input.c"
    "${patches}/console-releases.patch"
    "${input_source}"
)
include(NuttX.cmake)

if(BUILD_TESTING)
    # Live play needs the same composite padding and sprite clamp as DEMO1.
    set(command_sources ${reference_sources} "${demo1_dir}/r_data.c" "${demo1_dir}/r_things.c")
    list(REMOVE_ITEM command_sources "${engine}/i_input.c" "${engine}/i_timer.c")
    add_library(
        doom-console-native
        OBJECT
        EXCLUDE_FROM_ALL
        console_input.c
        "${input_source}"
        ${command_sources}
    )
    target_include_directories(doom-console-native PUBLIC "${engine}" "${CMAKE_CURRENT_SOURCE_DIR}")
    target_compile_definitions(
        doom-console-native
        PUBLIC ${doomgeneric_defines} DOOMGENERIC_BENCH_NATIVE
    )
    target_compile_options(
        doom-console-native
        PUBLIC -O2 -funsigned-char ${doomgeneric_compile_options}
    )
    foreach(test IN ITEMS command level)
        set(target "doom-${test}-test")
        add_executable(
            ${target}
            EXCLUDE_FROM_ALL
            console_game.c
            "${PROJECT_SOURCE_DIR}/tests/software/doom_${test}s.c"
        )
        target_link_libraries(${target} PRIVATE doom-console-native)
        set_target_properties(
            ${target}
            PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/${target}"
        )
    endforeach()
    target_sources(doom-level-test PRIVATE console_buttons.c)
    target_link_libraries(doom-level-test PRIVATE button-stream-native)
    add_dependencies(doom-level-test doomgeneric-wad)
    add_test(
        NAME doom.console.levels
        COMMAND doom-level-test "${doomgeneric_wad}" "${CACHED_CPU_HZ}"
    )
    add_test(
        NAME doom.console.walk
        COMMAND
            "${Python3_EXECUTABLE}" -I -B "${PROJECT_SOURCE_DIR}/tests/software/check_doom_walk.py"
            "$<TARGET_FILE:doom-level-test>" "${doomgeneric_wad}" "${CACHED_CPU_HZ}"
    )
    add_test(
        NAME doom.console.commands
        COMMAND
            "${Python3_EXECUTABLE}" -I -B
            "${PROJECT_SOURCE_DIR}/tests/software/check_doom_commands.py"
            "$<TARGET_FILE:doom-command-test>" "${CACHED_CPU_HZ}"
    )
    set_tests_properties(
        doom.console.commands
        doom.console.levels
        doom.console.walk
        PROPERTIES LABELS "doom;guest-ci" TIMEOUT 60
    )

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
    set_tests_properties(doom.tp1.zone-pressure PROPERTIES LABELS "doom;guest-ci" TIMEOUT 60)

    add_executable(
        doom-status-number-test
        EXCLUDE_FROM_ALL
        "${PROJECT_SOURCE_DIR}/tests/software/doom_status_number.c"
        "${demo1_dir}/st_lib.c"
    )
    target_include_directories(doom-status-number-test PRIVATE "${engine}")
    target_compile_definitions(
        doom-status-number-test
        PRIVATE ${doomgeneric_defines} DOOMGENERIC_LIVE
    )
    target_compile_features(doom-status-number-test PRIVATE c_std_17)
    set_target_properties(
        doom-status-number-test
        PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/doom-status-number-test"
    )
    add_test(NAME doom.status.numbers COMMAND doom-status-number-test)
    set_tests_properties(doom.status.numbers PROPERTIES LABELS "doom;guest-ci" TIMEOUT 60)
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
        C_OPTIONS ${doomgeneric_paths} -ffunction-sections -fdata-sections
        LINK_OPTIONS --gc-sections --defsym=__stack_reserve=65536
    )
    add_dependencies(doom-index-live-rd32imd-${tp} doomgeneric-headers doomgeneric-wad)
endforeach()
