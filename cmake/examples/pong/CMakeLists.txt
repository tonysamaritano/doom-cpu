cmake_minimum_required(VERSION 3.28)
project(pong_example LANGUAGES CXX)

include(CTest)
find_package(verilator REQUIRED CONFIG)
set(rtl_dir "${DOOM_CPU_SOURCE_DIR}/rtl/examples/pong")
add_library(pong_model STATIC)
target_compile_features(pong_model PUBLIC cxx_std_17)
if(BUILD_TESTING)
    set(coverage_option COVERAGE)
endif()
verilate(pong_model
    ${coverage_option}
    TOP_MODULE pong
    PREFIX Vpong
    SOURCES
        "${rtl_dir}/pong.v"
        "${rtl_dir}/pong_timing.v"
        "${rtl_dir}/pong_game.v"
        "${rtl_dir}/pong_render.v"
    INCLUDE_DIRS "${rtl_dir}"
    VERILATOR_ARGS --language 1364-2005
)

if(BUILD_TESTING)
    add_subdirectory("${DOOM_CPU_SOURCE_DIR}/tests/rtl/pong" tests)
endif()
if(APPLE)
    add_subdirectory("${DOOM_CPU_SOURCE_DIR}/src/examples/pong" viewer)
endif()
