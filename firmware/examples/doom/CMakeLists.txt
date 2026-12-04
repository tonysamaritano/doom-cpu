set(output "${PROJECT_BINARY_DIR}/targets/doom-rd32im-compile")
set(engine "${PROJECT_SOURCE_DIR}/third_party/doomgeneric/doomgeneric")
if(NOT EXISTS "${engine}/doomgeneric.c")
    add_custom_target(doom-rd32im-compile
        COMMAND "${CMAKE_COMMAND}" -E echo "Run git submodule update --init third_party/doomgeneric and reconfigure"
        COMMAND "${CMAKE_COMMAND}" -E false VERBATIM)
    return()
endif()

include(Engine.cmake)
include(Headers.cmake)
file(MAKE_DIRECTORY "${output}")
set(objects "")
foreach(source IN LISTS doom_engine_sources)
    cmake_path(GET source STEM name)
    doom_cpu_compile_c("${name}" "${source}" "${output}" O2
        OPTIONS -march=rd32im ${doom_header_options} ${doom_engine_options}
        DEPENDS ${doom_header_dependencies})
    list(APPEND objects "${output}/${name}.o")
endforeach()
add_custom_target(doom-rd32im-compile DEPENDS ${objects})
add_dependencies(doom-rd32im-compile clang doom-rd32im-headers)

if(BUILD_TESTING)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    add_test(NAME doom.engine.rd32im-objects
        COMMAND "${Python3_EXECUTABLE}" "${PROJECT_SOURCE_DIR}/tests/firmware/check_doomgeneric_objects.py"
            --source-dir "${engine}" --objects-dir "${output}" --llvm-bin "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin")
    add_custom_target(check-doom-rd32im
        COMMAND "${CMAKE_CTEST_COMMAND}" --output-on-failure -R "^doom[.]engine[.]rd32im-objects$"
        WORKING_DIRECTORY "${PROJECT_BINARY_DIR}" DEPENDS doom-rd32im-compile llvm-readobj llvm-objdump VERBATIM)
endif()
