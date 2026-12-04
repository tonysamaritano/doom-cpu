set(upstream "${PROJECT_SOURCE_DIR}/third_party/doom_tiny")
set(output "${PROJECT_BINARY_DIR}/targets/doom-rd32im-compile")
set(engine "${output}/source")
set(object_dir "${output}/doom_tiny")
if(NOT EXISTS "${upstream}/src/pd_render.cpp")
    add_custom_target(doom-rd32im-compile
        COMMAND "${CMAKE_COMMAND}" -E echo "Run git submodule update --init third_party/doom_tiny and reconfigure"
        COMMAND "${CMAKE_COMMAND}" -E false VERBATIM)
    return()
endif()

find_package(Python3 REQUIRED COMPONENTS Interpreter)
include(Engine.cmake)
include(Headers.cmake)
set(prepared_sources ${doom_engine_c_sources} src/pd_render.cpp)
list(TRANSFORM prepared_sources PREPEND "${engine}/")
file(GLOB_RECURSE upstream_inputs CONFIGURE_DEPENDS "${upstream}/src/*")
set(stamp "${output}/prepared.stamp")
add_custom_command(OUTPUT "${stamp}" BYPRODUCTS ${prepared_sources}
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_SOURCE_DIR}/prepare.py" "${upstream}" "${engine}"
    COMMAND "${CMAKE_COMMAND}" -E touch "${stamp}"
    DEPENDS prepare.py engine.py renderer.py platform_port.py ${upstream_inputs}
    VERBATIM)

file(MAKE_DIRECTORY "${object_dir}")
set(objects "")
foreach(source IN LISTS prepared_sources doom_engine_adapter_sources)
    cmake_path(GET source STEM name)
    if("${object_dir}/${name}.o" IN_LIST objects)
        message(FATAL_ERROR "Duplicate Doom engine object name: ${name}")
    endif()
    set(source_options "")
    if(source IN_LIST prepared_sources)
        set(source_options ${doom_engine_vendor_options})
    else()
        set(source_options -isystem "${engine}/src" -isystem "${engine}/src/doom" -isystem "${engine}/src/pico")
    endif()
    doom_cpu_compile_source("${name}" "${source}" "${object_dir}" Oz
        OPTIONS -march=rd32im -DNDEBUG -ffunction-sections -fdata-sections ${doom_header_options} ${doom_engine_options} ${source_options}
        DEPENDS "${stamp}" ${doom_header_dependencies})
    list(APPEND objects "${object_dir}/${name}.o")
endforeach()
set(archive "${output}/libdoom_tiny.a")
doom_cpu_archive_objects("${archive}" "${CMAKE_CURRENT_SOURCE_DIR}/Engine.cmake" ${objects})
add_custom_target(doom-rd32im-compile DEPENDS "${archive}")
add_dependencies(doom-rd32im-compile clang doom-rd32im-headers llvm-archive-tools)

if(BUILD_TESTING)
    set(combined "${output}/doom_tiny.rel.o")
    set(linker "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/lld")
    add_custom_command(OUTPUT "${combined}"
        COMMAND "${linker}" -flavor gnu -r --whole-archive "${archive}" -o "${combined}"
        DEPENDS "${archive}" "${linker}" VERBATIM)
    string(REPLACE ";" "\n" object_lines "${objects}")
    file(GENERATE OUTPUT "${output}/objects.txt" CONTENT "${object_lines}\n")
    add_test(NAME doom.engine.rd32im-objects
        COMMAND "${Python3_EXECUTABLE}" "${PROJECT_SOURCE_DIR}/tests/firmware/check_doom_objects.py"
            --combined "${combined}" --manifest "${output}/objects.txt" --objects-dir "${object_dir}" --llvm-bin "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin")
    add_custom_target(check-doom-rd32im
        COMMAND "${CMAKE_CTEST_COMMAND}" --output-on-failure -R "^doom[.]engine[.]rd32im-objects$"
        WORKING_DIRECTORY "${PROJECT_BINARY_DIR}" DEPENDS "${combined}" doom-rd32im-compile lld llvm-readobj llvm-objdump VERBATIM)
endif()
