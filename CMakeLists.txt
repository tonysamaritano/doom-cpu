cmake_minimum_required(VERSION 3.28)
project(doom_cpu LANGUAGES C CXX)

set(DOOM_CPU_DOWNLOAD_DIR "${PROJECT_BINARY_DIR}/downloads")
set(DOOM_CPU_TOOLCHAIN_DIR "${PROJECT_BINARY_DIR}/toolchain")

include(cmake/Verilator.cmake)
