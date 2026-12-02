cmake_minimum_required(VERSION 3.28)
# Give the Autoconf and CMake sub-builds the same SDK on a fresh macOS build.
if(CMAKE_HOST_APPLE AND NOT DEFINED ENV{SDKROOT})
    set(CMAKE_OSX_SYSROOT macosx CACHE STRING "macOS SDK")
endif()
project(doom_cpu LANGUAGES C CXX)

set(DOOM_CPU_DOWNLOAD_DIR "${PROJECT_BINARY_DIR}/downloads")
set(DOOM_CPU_TOOLCHAIN_DIR "${PROJECT_BINARY_DIR}/toolchain")

include(cmake/Verilator.cmake)
include(cmake/Yosys.cmake)

include(CTest)
include(cmake/PongExample.cmake)
