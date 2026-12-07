set(upstream "${PROJECT_SOURCE_DIR}/third_party/doom_tiny")
set(output "${PROJECT_BINARY_DIR}/targets/doom-rd32im-compile")
set(engine "${output}/source")
set(object_dir "${output}/doom_tiny")
file(GLOB_RECURSE upstream_files RELATIVE "${upstream}" CONFIGURE_DEPENDS "${upstream}/src/*")
if(NOT "src/pd_render.cpp" IN_LIST upstream_files)
    add_custom_target(doom-rd32im-compile
        COMMAND "${CMAKE_COMMAND}" -E echo "Run git submodule update --init third_party/doom_tiny"
        COMMAND "${CMAKE_COMMAND}" -E false VERBATIM)
    add_custom_target(doom-e1m1 DEPENDS doom-rd32im-compile)
    add_custom_target(doom-demo DEPENDS doom-rd32im-compile)
    add_custom_target(doom-index-bench DEPENDS doom-rd32im-compile)
    add_custom_target(doom-index-bench-rd32i DEPENDS doom-rd32im-compile)
    foreach(suffix IN ITEMS "" -rd32i)
        add_custom_target(benchmark-doom-index${suffix} DEPENDS doom-index-bench${suffix})
        if(BUILD_TESTING)
            add_custom_target(check-doom-index${suffix} DEPENDS doom-index-bench${suffix})
        endif()
    endforeach()
    if(BUILD_TESTING)
        add_custom_target(doom-test-inputs DEPENDS doom-rd32im-compile)
        add_custom_target(check-doom-rd32im DEPENDS doom-rd32im-compile)
        add_custom_target(check-doom-demo DEPENDS doom-demo)
        add_custom_target(check-doom-e1m1 DEPENDS doom-e1m1)
    endif()
    if(APPLE)
        add_custom_target(view-doom-demo DEPENDS doom-demo)
        add_custom_target(view-doom-e1m1 DEPENDS doom-e1m1)
    endif()
    return()
endif()

find_package(Python3 REQUIRED COMPONENTS Interpreter)
include(Engine.cmake)
include(Headers.cmake)
set(prepared_sources ${doom_engine_c_sources} src/pd_render.cpp)
list(TRANSFORM prepared_sources PREPEND "${engine}/")
list(TRANSFORM upstream_files PREPEND "${upstream}/" OUTPUT_VARIABLE upstream_inputs)
list(TRANSFORM upstream_files PREPEND "${engine}/" OUTPUT_VARIABLE prepared_files)
set(stamp "${output}/prepared.stamp")
# Include the configured inventory in the command to rerun it on file removal.
add_custom_command(OUTPUT "${stamp}" BYPRODUCTS ${prepared_files}
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_SOURCE_DIR}/prepare.py"
        "${upstream}" "${engine}" ${upstream_files}
    COMMAND "${CMAKE_COMMAND}" -E touch "${stamp}"
    DEPENDS prepare.py engine.py renderer.py platform_port.py ${upstream_inputs}
    VERBATIM)
add_custom_command(OUTPUT "${object_dir}"
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${object_dir}" VERBATIM)
add_custom_target(doom-rd32im-source DEPENDS "${stamp}" "${object_dir}")

function(doom_compile_engine_object arch name source directory)
    if(source IN_LIST prepared_sources)
        set(source_options ${doom_engine_vendor_options})
    else()
        set(source_options -isystem "${engine}/src" -isystem "${engine}/src/doom" -isystem "${engine}/src/pico")
    endif()
    doom_cpu_compile_source("${name}" "${source}" "${directory}" Oz
        OPTIONS "-march=${arch}" -DNDEBUG ${ARGN} -ffunction-sections -fdata-sections
            ${doom_header_options} ${doom_engine_options} ${source_options}
        DEPENDS doom-rd32im-source doom-rd32im-headers)
endfunction()

set(objects "")
foreach(source IN LISTS prepared_sources doom_engine_adapter_sources)
    cmake_path(GET source STEM name)
    if("${object_dir}/${name}.o" IN_LIST objects)
        message(FATAL_ERROR "Duplicate Doom engine object name: ${name}")
    endif()
    doom_compile_engine_object(rd32im "${name}" "${source}" "${object_dir}")
    list(APPEND objects "${object_dir}/${name}.o")
endforeach()
set(archive "${output}/libdoom_tiny.a")
doom_cpu_archive_objects("${archive}" "${CMAKE_CURRENT_SOURCE_DIR}/Engine.cmake" ${objects})
add_custom_target(doom-rd32im-compile DEPENDS "${archive}")
add_dependencies(doom-rd32im-compile clang llvm-archive-tools)

add_custom_target(rd32im-doom-tiny DEPENDS doom-rd32im-compile)
set_target_properties(rd32im-doom-tiny PROPERTIES
    DOOM_CPU_ARCHIVE "${archive}" DOOM_CPU_C_OPTIONS "-I${doom_engine_adapter_include}")

set(whx "${upstream}/doom1.whx")
set(game_dir "${PROJECT_BINARY_DIR}/targets/doom-e1m1")
set(game_framebuffer 0x10060000)
set(game_linker "${CMAKE_CURRENT_SOURCE_DIR}/rom.ld")
set(game_sections LINKER_SCRIPT "${game_linker}" ROM_SECTIONS .doom_whx)
set(game_link_options --gc-sections "--defsym=__doom_framebuffer_base=${game_framebuffer}")
set(game_link_args ${game_sections} LINK_OPTIONS ${game_link_options})
foreach(image IN ITEMS doom-e1m1 doom-demo)
    set(mode_options "")
    if(image STREQUAL "doom-demo")
        set(mode_options -DDOOM_PLAY_DEMO)
    endif()
    doom_cpu_add_firmware_image(${image}
        PROFILE rd32im-doom STARTUP CRT0 CONSOLE UART_STDIO OPTIMIZATION Oz
        SOURCES main.c lcd.S whx.S
        LIBRARIES doom-tiny libc builtins ASM_INCLUDES "${whx}"
        C_HEADERS stdio.h
        C_OPTIONS ${mode_options} -DNDEBUG -ffunction-sections -fdata-sections
        ${game_link_args})
endforeach()
function(doom_add_indexed_image arch image)
    set(index_dir "${PROJECT_BINARY_DIR}/targets/${image}")
    set(video_sources "${engine}/src/pd_render.cpp" "${engine}/src/pico/i_video.c")
    set(sources ${prepared_sources} ${doom_engine_adapter_sources})
    list(REMOVE_ITEM sources ${video_sources})
    list(APPEND sources ${video_sources})

    set(index_objects "")
    foreach(source IN LISTS sources)
        cmake_path(GET source STEM name)
        if(source IN_LIST video_sources)
            doom_compile_engine_object("${arch}" "${name}" "${source}" "${index_dir}" -DDOOM_INDEXED_BENCH)
            list(APPEND index_objects "${index_dir}/${name}.o")
        elseif(arch STREQUAL "rd32im")
            # The RD32IM LCD and indexed images share the game objects.
            list(APPEND index_objects "${object_dir}/${name}.o")
        else()
            doom_compile_engine_object("${arch}" "${name}" "${source}" "${index_dir}")
            list(APPEND index_objects "${index_dir}/${name}.o")
        endif()
    endforeach()
    set(index_archive "${index_dir}/libdoom_tiny_indexed.a")
    doom_cpu_archive_objects("${index_archive}" "${CMAKE_CURRENT_SOURCE_DIR}/Engine.cmake" ${index_objects})
    add_custom_target(${arch}-doom-tiny-indexed DEPENDS "${index_archive}")
    add_dependencies(${arch}-doom-tiny-indexed clang llvm-archive-tools)
    set_target_properties(${arch}-doom-tiny-indexed PROPERTIES
        DOOM_CPU_ARCHIVE "${index_archive}" DOOM_CPU_C_OPTIONS "-I${doom_engine_adapter_include}")
    doom_cpu_add_firmware_image(${image}
        PROFILE ${arch}-index-bench STARTUP CRT0 CONSOLE STDIO OPTIMIZATION Oz
        SOURCES benchmark_main.c benchmark_markers.S whx.S
        LIBRARIES doom-tiny-indexed libc builtins ASM_INCLUDES "${whx}"
        C_HEADERS string.h
        C_OPTIONS -DDOOM_INDEXED_BENCH -DNDEBUG -ffunction-sections -fdata-sections
        ${game_sections} LINK_OPTIONS ${game_link_options} --defsym=__doom_framebuffer_bytes=64000)
endfunction()
doom_add_indexed_image(rd32im doom-index-bench)
doom_add_indexed_image(rd32i doom-index-bench-rd32i)
include("${PROJECT_SOURCE_DIR}/tests/firmware/IndexBenchmark.cmake")

get_property(game_runner GLOBAL PROPERTY DOOM_CPU_SOC.rd32im-doom.RUNNER)
get_target_property(game_sim ${game_runner} DOOM_CPU_RUNNER_EXECUTABLE)
set(game_display_args --cycles 40000000 --stop-on-line "DOOM E1M1 FRAME READY"
    --spi-lcd)
set(game_image "${game_dir}/doom-e1m1.bin")
if(APPLE)
    add_custom_target(view-doom-demo
        COMMAND rd32-interpreter --profile rd32im-doom --lcd-window --frame-rate 35
            --max-steps 60000000000 --stop-on-line "DEMO1 COMPLETE"
            "${PROJECT_BINARY_DIR}/targets/doom-demo/doom-demo.bin"
        DEPENDS doom-demo rd32-interpreter USES_TERMINAL VERBATIM)
    add_custom_target(view-doom-e1m1
        COMMAND "${game_sim}" ${game_display_args} --framebuffer-window "${game_image}"
        DEPENDS doom-e1m1 ${game_runner} USES_TERMINAL VERBATIM)
endif()
if(BUILD_TESTING)
    include("${PROJECT_SOURCE_DIR}/tests/firmware/Doom.cmake")
endif()
