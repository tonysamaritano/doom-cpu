cmake_minimum_required(VERSION 3.28)
project(doom_cpu_simulation LANGUAGES CXX)

# Only the macOS window and viewer subdirectories enable Objective-C++.
if(APPLE AND NOT DEFINED CMAKE_OBJCXX_COMPILER)
    set(CMAKE_OBJCXX_COMPILER "${CMAKE_CXX_COMPILER}")
endif()

include(CTest)
include("${CMAKE_CURRENT_LIST_DIR}/Verilate.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../../Design.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/VerilatorOptions.cmake")
include("${DOOM_CPU_SIM_MANIFEST}")
doom_cpu_resolve_design("${DOOM_CPU_SIM_DESIGN}" "${DOOM_CPU_SIM_CONFIG}" design)
doom_cpu_verilator_options(design verilator_options)
if(BUILD_TESTING AND design_SIM_TESTS)
    set(coverage_option COVERAGE)
endif()

set(model_target "${DOOM_CPU_SIM_DESIGN}_model")
add_library(${model_target} STATIC)
target_compile_features(${model_target} PUBLIC cxx_std_17)
doom_cpu_verilate(
    ${model_target}
    "${design_TOP}"
    ${coverage_option}
    SOURCES ${design_SOURCES}
    HEADERS ${design_HEADERS} ${design_SIM_PROBES}
    OPTIONS ${verilator_options} ${design_SIM_PROBES}
)

if(BUILD_TESTING AND design_SIM_TESTS)
    # Only the simulation suite belongs to this provider. A sibling viewer
    # can have its own tests and hardware prerequisites.
    block()
        cmake_path(GET CMAKE_BINARY_DIR FILENAME provider)
        list(APPEND CMAKE_DIRECTORY_LABELS "rtl-provider-${provider}")
        add_subdirectory("${design_SIM_TESTS}" tests)
    endblock()
endif()
if(APPLE AND design_SIM_VIEWER)
    add_subdirectory("${design_SIM_VIEWER}" viewer)
endif()

if(DOOM_CPU_SIM_APP)
    add_subdirectory("${DOOM_CPU_SIM_APP}" app)
elseif(design_SIM_APP)
    add_subdirectory("${design_SIM_APP}" app)
endif()
