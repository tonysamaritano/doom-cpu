cmake_minimum_required(VERSION 3.28)
project(doom_cpu_simulation LANGUAGES CXX)

include(CTest)
find_package(verilator REQUIRED CONFIG)
include("${CMAKE_CURRENT_LIST_DIR}/../../Design.cmake")
include("${DOOM_CPU_SIM_MANIFEST}")
doom_cpu_resolve_design("${DOOM_CPU_SIM_DESIGN}" "${DOOM_CPU_SIM_CONFIG}" design)

if(design_HDL STREQUAL "verilog-2005")
    set(verilator_language 1364-2005)
else()
    message(FATAL_ERROR "Unsupported Verilator design language '${design_HDL}'")
endif()

list(TRANSFORM design_DEFINES PREPEND "-D" OUTPUT_VARIABLE define_args)
list(TRANSFORM design_PARAMETERS PREPEND "-G" OUTPUT_VARIABLE parameter_args)
list(TRANSFORM design_INCLUDE_DIRS PREPEND "-I" OUTPUT_VARIABLE include_args)
if(BUILD_TESTING AND design_SIM_TESTS)
    set(coverage_option COVERAGE)
endif()

set(model_target "${DOOM_CPU_SIM_DESIGN}_model")
add_library(${model_target} STATIC)
target_compile_features(${model_target} PUBLIC cxx_std_17)
verilate(${model_target}
    ${coverage_option}
    TOP_MODULE "${design_TOP}"
    PREFIX "V${design_TOP}"
    SOURCES ${design_SOURCES}
    VERILATOR_ARGS --language "${verilator_language}" ${include_args} ${define_args} ${parameter_args}
)

if(BUILD_TESTING AND design_SIM_TESTS)
    add_subdirectory("${design_SIM_TESTS}" tests)
endif()
if(APPLE AND design_SIM_VIEWER)
    add_subdirectory("${design_SIM_VIEWER}" viewer)
endif()

if(DOOM_CPU_SIM_APP)
    add_subdirectory("${DOOM_CPU_SIM_APP}" app)
elseif(design_SIM_APP)
    add_subdirectory("${design_SIM_APP}" app)
endif()
