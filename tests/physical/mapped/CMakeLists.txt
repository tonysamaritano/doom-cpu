cmake_minimum_required(VERSION 3.28)
project(doom_cpu_mapped_core LANGUAGES CXX)
enable_testing()
include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/flows/simulation/Verilate.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/Design.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/designs/RiscDoomCore.cmake")
doom_cpu_resolve_design(risc_doom_core "${DOOM_CPU_SIM_CONFIG}" design)

# Both harnesses use the coverage API even when the model has no coverage counters.
add_library(risc_doom_core_model STATIC "${VERILATOR_ROOT}/include/verilated_cov.cpp")
target_compile_features(risc_doom_core_model PUBLIC cxx_std_17)
doom_cpu_verilate(
    risc_doom_core_model
    "${design_TOP}"
    SOURCES "${DOOM_CPU_MAPPED_MODEL}" "${CMAKE_BINARY_DIR}/cells.v"
)
add_subdirectory("${design_SIM_TESTS}" tests)
